use std::fs::{self, OpenOptions};
use std::ops::Range;
use std::sync::Arc;

use postbox_core::downloads::{Arrival, MediaPart, PartRequest, Priority};
use postbox_core::media_box::Lifetime;
use postbox_core::media_files::Opened;
use postbox_core::media_map::MediaMap;
use postbox_core::metadata::MediaEncryptionKey;
use serde_json::{json, Value};

use crate::downloads::{data, many, Session};
use crate::media_box::{is_present, wait_until, Media, DAY, SECRET};
use crate::media_contents::{numbered_key, optional, raw};
use crate::media_files::payload;
use crate::representations::{base64, gap_media, reader, temporary};
use crate::system::symlink;
use crate::{bytes, hex, list, long, text};

const ID: &str = "resource";

fn encoded(data: Option<Vec<u8>>) -> Value {
    json!(data.map(|data| base64(&data)))
}

fn on_disk(path: &str, range: Range<usize>) -> Vec<u8> {
    fs::read(path).expect("file")[range].to_vec()
}

fn signature(path: &str) -> Value {
    json!(hex(&on_disk(path, 0..8)))
}

fn nonce(path: &str) -> Value {
    json!(hex(&on_disk(path, 16..32)))
}

fn size(path: &str) -> Value {
    json!(fs::metadata(path).expect("file").len())
}

fn described(part: &MediaPart, content: Option<Vec<u8>>) -> Value {
    json!([part.offset, part.size, part.is_complete, optional(content)])
}

impl Session<'_> {
    fn first_part(&mut self, request: PartRequest) -> Vec<Value> {
        self.watch_part("first", request, described);
        self.stop("first");
        self.log.take("first")
    }

    fn statuses(&mut self, size: Option<i64>) -> Vec<Value> {
        self.watch_status(size);
        self.stop("status");
        self.log.take("status")
    }

    fn cancelled(&mut self) {
        self.download("cancelled", None, Priority::Default);
        self.stop("cancelled");
    }
}

impl Media {
    fn encrypts(&self, key: Option<MediaEncryptionKey>) {
        self.set_key(key);
        self.files.encryption().set_encrypts_writes(true);
    }

    fn nested(&self, name: &str) -> Media {
        Media::reopen(&self.path(name), false)
    }

    fn fetch(&self, range: Range<i64>, arrivals: Vec<Arrival>) -> Value {
        json!(Session::new(self, ID).fetch(range, arrivals))
    }

    fn content(&self, id: &str) -> Option<Vec<u8>> {
        reader(self.files.encryption(), &self.path(id)).and_then(|reader| reader.read_all())
    }

    fn plain_part(&self, id: &str, range: Range<i64>) -> Option<Vec<u8>> {
        let paths = self.files.paths(id);
        let reader = [paths.complete, paths.partial].iter().find_map(|path| reader(self.files.encryption(), path));
        reader.filter(|reader| !reader.is_encrypted()).and_then(|_| self.files.read(id, range))
    }

    fn window(&self, id: &str, range: &Range<i64>) -> [Option<Vec<u8>>; 2] {
        let request = PartRequest { range: Some(range.clone()), ..PartRequest::default() };
        let part = Session::new(self, id).first_part(request).swap_remove(0);
        let content = part[3].as_str().filter(|_| part[2] == true).map(|_| bytes(&part[3]));
        [self.files.read(id, range.clone()), content]
    }

    fn window_rows(&self, id: &str, range: &Range<i64>) -> Value {
        json!(self
            .window(id, range)
            .map(|content| json!([base64(content.as_deref().unwrap_or_default()), content.is_some()])))
    }

    fn unreadable(&self) -> Vec<Value> {
        vec![
            json!(self.files.encryption().is_configured()),
            encoded(self.content(ID)),
            encoded(self.plain_part(ID, 0..100)),
            json!(self.files.file(ID).size),
            self.window_rows(ID, &(0..100))[0].clone(),
            self.window_rows(ID, &(0..100))[1].clone(),
        ]
    }

    pub fn stored_ranges(&self, id: &str) -> Vec<Value> {
        let mut session = Session::new(self, id);
        session.watch_ranges();
        session.stop("ranges");
        session.log.take("ranges").swap_remove(0).as_array().cloned().expect("ranges")
    }

    pub fn fetch_whole(&self, id: &str, content: Vec<u8>) -> Vec<Value> {
        let mut session = Session::new(self, id);
        session.download("whole", None, Priority::Default);
        let calls = vec![id; session.started()];
        session.send(Arrival::Data { offset: 0, data: content, is_last: true });
        let source = if session.log.take("whole") != ["done"] {
            "error"
        } else if calls.is_empty() {
            "local"
        } else {
            "remote"
        };
        vec![json!(source), json!(calls)]
    }

    pub fn opened_downloads(&self, ids: &[Value]) -> Vec<Value> {
        let opened = || {
            let mut ids = self.files.open_downloads();
            ids.sort();
            json!(ids)
        };
        let before = opened();
        let mut sessions: Vec<_> = ids.iter().map(|id| Session::new(self, text(id))).collect();
        sessions.iter_mut().for_each(|session| _ = session.watch_ranges());
        let watched = opened();
        sessions[0].stop("ranges");
        let retained = opened();
        drop(sessions);
        self.files.finish_writes();
        vec![before, watched.clone(), retained, opened(), watched]
    }

    fn leave_cancelled(&self) {
        let map = self.path("map");
        MediaMap::default().write(&map).expect("map");
        self.leave(ID, Some(&[]), Some(&fs::read(map).expect("map")), 2 * DAY);
    }
}

fn started(size: i64, content: &[u8]) -> Vec<Arrival> {
    vec![Arrival::Size(size), data(0, content)]
}

pub fn statuses(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::open(directory, "extra-media", false);
    let content = bytes(&op[3]);
    let mut session = Session::new(&media, "fixture");
    let mut other = Session::new(&media, "fixture");
    let mut last = || other.statuses(Some(8)).swap_remove(0);
    session.watch_status(Some(8));
    let mut output = vec![last(), json!(media.files.open_downloads())];
    session.store(0, content.clone());
    output.push(last());
    media.purge("fixture", false);
    output.push(json!(session.log.take("status")));
    media.files.resume("fixture");
    media.store("fixture", content);
    output.extend([last(), last()]);
    output
}

pub fn parts(directory: &str, op: &[Value]) -> Vec<Value> {
    let (media, id) = (Media::open(directory, "extra-media", false), "fixture");
    if op[2] == true {
        media.protect(91, 31, true);
    }
    let is_partial = op[4] == true;
    match is_partial {
        true => Session::new(&media, id).store(0, bytes(&op[3])),
        false => assert!(media.store(id, bytes(&op[3])), "stored"),
    }
    let row = |window: &Value| {
        let range = long(&window[0])..long(&window[1]);
        let content = media.files.read(id, range.clone()).filter(|content| !content.is_empty());
        let plain = media.plain_part(id, range).filter(|content| !content.is_empty());
        let limited = content.map(|content| content[..content.len().min(long(&window[2]) as usize)].to_vec());
        json!([optional(limited), optional(plain)])
    };
    let mut output: Vec<_> = list(&op[5]).iter().map(row).collect();
    if !is_partial {
        let link = media.files.complete_path(id, Some("jpg")).expect("link");
        let linked = media.contents.reader(&link).expect("content");
        output.push(json!([optional(media.files.read(id, 1..4)), optional(linked.read_all()), linked.is_encrypted()]));
    }
    output
}

pub fn retried(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = gap_media(directory, op);
    let content = bytes(&op[3]);
    let mut session = Session::new(&media, "finished");
    let place = |part: &MediaPart, _| json!([part.offset, part.size, part.is_complete]);
    session.watch_part("parts", PartRequest { range: Some(20..30), ..PartRequest::default() }, place);
    let whole = Arrival::Data { offset: 0, data: content.clone(), is_last: true };
    for arrival in [Arrival::Copy(Box::new(|_| Ok(()))), whole] {
        session.download("outcomes", None, Priority::Default);
        session.send(arrival);
        session.stop("outcomes");
    }
    let parts: Vec<_> = session.log.take("parts").into_iter().filter(Value::is_array).collect();
    let mut output = vec![json!(session.log.take("outcomes")), json!(parts)];

    let paths = media.files.paths("unlinked");
    fs::write(&paths.partial, &content).expect("file");
    let mut map = MediaMap::default();
    map.fill(0..content.len() as i64);
    map.truncate(content.len() as i64);
    map.write(&paths.meta()).expect("map");
    let mut session = Session::new(&media, "unlinked");
    session.watch_ranges();
    session.download_from("linked", None, Priority::Default, &["linked"]);
    let finished = session.log.take("ranges").into_iter().map(|row| match row {
        row if row == "done" => json!("rangeComplete"),
        row => row,
    });
    output.extend(finished.chain(session.log.take("linked")));
    output.push(optional(media.contents.read(&paths.complete)));
    output
}

pub fn transferred(directory: &str, op: &[Value]) -> Vec<Value> {
    let (media, id, copy) = (gap_media(directory, op), "gap", "second");
    let [source, destination] = ["input", "output"].map(|name| format!("{directory}/{name}"));
    let encryption = media.files.encryption();
    let key = encryption.key_provider().and_then(|provider| provider()).map(|key| key.id);
    let permit = |id| media.files.permit(id).expect("permit");
    let mut output = vec![json!(encryption.write_cipher().is_some()), json!(key), json!(media.files.file(id).size)];
    fs::write(&source, bytes(&op[3])).expect("file");
    output.push(json!(media.files.copy_in(&permit(copy), &source).is_ok()));
    media.files.move_in(&permit(id), &source).expect("moved");
    output.extend(media.window(id, &(2..12)).map(|content| json!([optional(content.clone()), content.is_some()])));
    let is_encrypted = media.contents.reader(&media.path(id)).map(|reader| reader.is_encrypted());
    let alias = media.files.complete_path(copy, Some("bin")).and_then(|path| media.contents.read(&path));
    output.push(json!([is_encrypted, optional(alias)]));
    media.files.move_out(&permit(id), &destination).expect("moved");
    output.push(json!([&source, &destination, &media.path(id)].map(|path| raw(path))));
    output.push(json!(media.files.copy_in(&permit(id), &source).is_ok()));
    output
}

fn takes_a_temporary_file(media: &Media) -> Vec<Value> {
    let file = temporary(&media.path("temporary"), &[0x22; 20]);
    vec![media.fetch(0..20, vec![Arrival::Temporary(file)]), raw(&media.path(ID))]
}

fn moved(media: &Media, content: &[u8]) -> Arrival {
    let path = media.path("download.tmp");
    fs::write(&path, content).expect("file");
    Arrival::Path(path)
}

fn tells_about_a_moved_file(media: &Media) -> Vec<Value> {
    let mut session = Session::new(media, ID);
    session.watch_ranges();
    session.watch_status(Some(20));
    session.fetch(0..20, vec![moved(media, &[0x33; 20])]);
    let (mut ranges, statuses) = (session.log.take("ranges"), session.log.take("status"));
    let is_finished = ranges.pop().is_some_and(|row| row == "done");
    vec![json!(is_finished), ranges.pop().expect("ranges"), statuses.last().expect("status")[0].clone()]
}

fn ignores_a_late_size(media: &Media) -> Vec<Value> {
    let outcome = media.fetch(0..20, vec![moved(media, &[0x55; 20]), Arrival::Size(20)]);
    vec![outcome, json!(is_present(&media.path(ID))), json!(is_present(&media.files.paths(ID).meta()))]
}

fn fails_without_a_file(media: &Media) -> Vec<Value> {
    let outcome = media.fetch(0..20, vec![Arrival::Path(media.path("missing"))]);
    vec![outcome, json!(is_present(&media.path(ID)))]
}

fn keeps_an_open_download(media: &Media) -> Vec<Value> {
    media.leave_cancelled();
    let mut session = Session::new(media, ID);
    session.download("active", None, Priority::Default);
    let is_open = media.has_partial(ID)[0];
    media.leave_cancelled();
    let removed = media.sweep();
    let kept = media.has_partial(ID);
    session.stop("active");
    let removed_later = media.sweep();
    let [partial, meta] = media.has_partial(ID);
    let [kept_partial, kept_meta] = kept;
    vec![
        json!(is_open),
        json!(removed),
        json!(kept_partial),
        json!(kept_meta),
        json!(removed_later),
        json!(partial),
        json!(meta),
    ]
}

fn starts_after_a_sweep(media: &Media) -> Vec<Value> {
    media.leave_cancelled();
    let removed = media.sweep();
    let mut session = Session::new(media, ID);
    session.download("again", None, Priority::Default);
    vec![json!(removed), json!(media.has_partial(ID)[1])]
}

fn links_nothing_suspended(media: &Media) -> Vec<Value> {
    media.store(SECRET, b"private".to_vec());
    media.files.suspend([SECRET]);
    let request = PartRequest { extension: Some("mp4".to_owned()), ..PartRequest::default() };
    let events = Session::new(media, SECRET).first_part(request);
    let is_finished = events.last().is_some_and(|event| event == "done");
    let link = media.path(&format!("{SECRET}.mp4"));
    vec![json!(is_finished), json!(events.iter().filter(|event| event.is_array()).count()), json!(is_present(&link))]
}

fn reads_plain_files(media: &Media) -> Vec<Value> {
    media.set_key(Some(numbered_key(1, 1)));
    let row = |(id, count): (&str, usize)| {
        media.store(id, payload(count, count as u32));
        let (path, end) = (media.path(id), count as i64);
        let file = media.files.file(id);
        let name = file.path.strip_prefix(&media.path("")).expect("path in the folder").to_owned();
        let ranges = [0..end, 0..10, 5..70, (end - 3).max(0)..end + 100].map(|range| media.window_rows(id, &range));
        let part = (count > 100).then(|| media.plain_part(id, 10..100)).flatten();
        let reader = reader(media.files.encryption(), &path).expect("reader");
        json!([
            encoded(fs::read(&path).ok()),
            [name, file.size, encoded(media.content(id))],
            ranges,
            encoded(part),
            [reader.is_encrypted(), encoded(reader.read_all())]
        ])
    };
    [("plain-small", 40), ("plain-large", 300_001), ("plain-empty", 0)].map(row).into()
}

fn writes_plain_files(media: &Media) -> Vec<Value> {
    media.set_key(Some(numbered_key(1, 1)));
    let content = payload(70_000, 1);
    let permit = |id| media.files.permit(id).expect("permit");
    let source = media.path("source");
    fs::write(&source, &content).expect("file");
    media.store("a", content.clone());
    let is_copied = media.files.copy_in(&permit("b"), &source).is_ok();
    media.files.move_in(&permit("c"), &source).expect("moved");
    let preview = media.represent("a", "preview", Lifetime::General, content.clone()).expect("preview");
    let session = Session::new(media, "p");
    session.store(100, content[100..200].to_vec());
    session.store(0, content[..100].to_vec());
    let [a, b, c] = ["a", "b", "c"].map(|id| raw(&media.path(id)));
    let partial = raw(&media.files.paths("p").partial);
    vec![a, json!(is_copied), b, c, json!(is_present(&source)), raw(&preview), partial]
}

fn writes_plain_without_a_key(media: &Media) -> Vec<Value> {
    media.encrypts(None);
    let content = payload(4096, 1);
    Session::new(media, "p").store(0, content[..100].to_vec());
    media.store("a", content);
    vec![raw(&media.path("a")), raw(&media.files.paths("p").partial)]
}

fn reads_encrypted_files(media: &Media) -> Vec<Value> {
    media.encrypts(Some(numbered_key(1, 1)));
    let path = media.path(ID);
    media.store(ID, payload(200_003, 1));
    let ranges = [0..1, 0..64, 1..65, 63..129, 100_000..200_003, 199_990..300_000];
    let output = vec![
        signature(&path),
        size(&path),
        json!(base64(&on_disk(&path, 64..1064))),
        json!(media.files.file(ID).size),
        encoded(media.content(ID)),
        encoded(media.files.read(ID, 13..63)),
        json!(ranges.map(|range| media.window(ID, &range).map(encoded))),
        encoded(media.plain_part(ID, 0..100)),
    ];
    let destination = media.path("moved-out");
    media.files.move_out(&media.files.permit(ID).expect("permit"), &destination).expect("moved");
    output.into_iter().chain([encoded(fs::read(destination).ok()), json!(is_present(&path))]).collect()
}

fn keeps_unreadable_files(media: &Media) -> Vec<Value> {
    media.encrypts(Some(numbered_key(1, 1)));
    media.store(ID, payload(10_000, 1));
    let source = media.path(ID);
    let keys = [Some(numbered_key(1, 2)), Some(numbered_key(2, 1)), None];
    let read = |(index, key): (usize, Option<MediaEncryptionKey>)| {
        let media = media.nested(&format!("reader-{index}"));
        media.files.encryption().set_encrypts_writes(key.is_none());
        media.set_key(key);
        let path = media.path(ID);
        fs::copy(&source, &path).expect("copy");
        let state = match media.files.encryption().open(&path) {
            Opened::Missing => "missing",
            Opened::Unavailable => "unavailable",
            Opened::Reader(_) => "reader",
        };
        let window = media.window_rows(ID, &(0..100));
        let mut session = Session::new(&media, ID);
        session.statuses(None);
        session.cancelled();
        let part = encoded(media.plain_part(ID, 0..100));
        json!([state, encoded(media.content(ID)), part, window[0], encoded(fs::read(&path).ok())])
    };
    let rows: Vec<_> = keys.into_iter().enumerate().map(read).collect();
    vec![signature(&source), encoded(fs::read(&source).ok()), json!(rows)]
}

fn treats_a_signature_as_content(media: &Media) -> Vec<Value> {
    let mut content = b"TGMBENC1\x01".to_vec();
    content.extend(payload(5000, 1));
    let end = content.len() as i64;
    media.store(ID, content.clone());
    let part = |id, range| media.window(id, &range).map(optional);
    let mut output = vec![
        json!(media.files.encryption().is_configured()),
        raw(&media.path(ID)),
        json!(media.files.file(ID).size),
        optional(media.content(ID)),
        json!([0..8, 0..64, 60..70, 0..end].map(|range| part(ID, range))),
        optional(media.plain_part(ID, 0..64)),
    ];
    let session = Session::new(media, "partial");
    session.store(0, content[..100].to_vec());
    session.store(100, content[100..200].to_vec());
    let plain = media.plain_part("partial", 0..150);
    output.extend([
        raw(&media.files.paths("partial").partial),
        optional(media.files.read("partial", 0..150)),
        json!(plain.map(|content| content.len())),
        json!(part("partial", 0..150)),
    ]);
    let preview = media.represent(ID, "preview", Lifetime::General, content).expect("preview");
    let cached = media.stored_representation(ID, "preview", Lifetime::General).swap_remove(2);
    let destination = media.path("moved-out");
    media.files.move_out(&media.files.permit(ID).expect("permit"), &destination).expect("moved");
    output.extend([raw(&preview), cached, raw(&destination)]);
    output
}

fn never_reuses_a_key_stream(media: &Media) -> Vec<Value> {
    media.encrypts(Some(numbered_key(1, 1)));
    let content = payload(4000, 1);
    let partial = media.files.paths(ID).partial;
    let (mut statuses, mut nonces, mut stored) = (Vec::new(), Vec::new(), Vec::new());
    let mut fetch = |arrivals| {
        statuses.push(media.fetch(0..4000, arrivals));
        if is_present(&partial) {
            nonces.push(nonce(&partial));
        }
    };
    let mut keep = || stored.push(json!(base64(&on_disk(&partial, 64..1064))));
    fetch(started(4000, &content[..1000]));
    keep();
    fetch(vec![data(500, &content[500..1500])]);
    keep();
    fetch(vec![Arrival::Header(vec![0xab; 100])]);
    let rotated = encoded(media.files.read(ID, 0..1500));
    let is_rotating = is_present(&format!("{partial}.mbrotate"));
    fetch(vec![data(1000, &[0x11; 100])]);
    fetch(vec![Arrival::Reset, data(0, &content[..10])]);
    let reset_size = size(&partial);
    fetch(vec![Arrival::Size(4000), data(10, &content[10..])]);
    nonces.truncate(5);
    vec![
        json!(statuses),
        json!(nonces),
        json!(stored),
        rotated,
        json!(is_rotating),
        reset_size,
        encoded(media.content(ID)),
    ]
}

fn locks_a_partial_file(media: &Media) -> Vec<Value> {
    media.encrypts(Some(numbered_key(1, 1)));
    let content = payload(1000, 1);
    let partial = media.files.paths(ID).partial;
    let written = media.fetch(0..1000, started(1000, &content[..400]));
    let before = raw(&partial);
    let locked = Media::reopen(&media.root, false);
    locked.files.encryption().set_encrypts_writes(true);
    let refused = locked.fetch(0..1000, vec![data(400, &content[400..])]);
    vec![written, refused, before, raw(&partial), json!(is_present(&media.path(ID)))]
}

fn completes_out_of_order(media: &Media) -> Vec<Value> {
    media.encrypts(Some(numbered_key(1, 1)));
    let content = payload(100_000, 1);
    let part = |range: Range<usize>| data(range.start as i64, &content[range]);
    let parts = vec![Arrival::Size(100_000), part(70_000..100_000), part(50_001..70_000), part(50_000..50_001)];
    let mut output = vec![media.fetch(50_000..100_000, parts)];
    let [_, window] = media.window(ID, &(60_000..60_100));
    output.extend([
        signature(&media.files.paths(ID).partial),
        json!(is_present(&media.path(ID))),
        json!([window.is_some(), encoded(window)]),
        encoded(media.files.read(ID, 69_990..70_010)),
        encoded(media.plain_part(ID, 69_990..70_010)),
    ]);
    let reopened = Media::reopen(&media.root, false);
    reopened.encrypts(Some(numbered_key(1, 1)));
    output.push(json!(reopened.window(ID, &(50_000..50_064))[1].is_some()));
    output.push(reopened.fetch(0..50_000, vec![part(1..50_000), Arrival::Header(content[..1].to_vec())]));
    let complete = reader(reopened.files.encryption(), &media.path(ID)).expect("reader");
    let [_, clipped] = reopened.window(ID, &(99_990..200_000));
    output.extend([
        json!(is_present(&media.path(ID))),
        json!(complete.is_encrypted()),
        json!(complete.content_size()),
        encoded(complete.read_all()),
        json!(clipped.map(|content| content.len())),
        json!(reopened.stored_ranges(ID)),
    ]);
    output
}

fn resumes_plain_and_locks_encrypted(media: &Media) -> Vec<Value> {
    let content = payload(1000, 1);
    let rest = || vec![data(400, &content[400..])];
    let paths = media.files.paths(ID);
    let mut output = vec![media.fetch(0..1000, started(1000, &content[..400])), raw(&paths.partial)];
    media.encrypts(Some(numbered_key(1, 1)));
    output.extend([media.fetch(400..1000, rest()), raw(&paths.complete)]);
    let other = media.nested("other");
    other.encrypts(Some(numbered_key(1, 1)));
    let paths = other.files.paths(ID);
    output.extend([other.fetch(0..1000, started(1000, &content[..400])), raw(&paths.partial)]);
    let locked = media.nested("other");
    locked.encrypts(Some(numbered_key(1, 9)));
    output.extend([locked.fetch(0..1000, rest()), raw(&paths.partial)]);
    output.extend([paths.meta(), paths.complete].map(|path| json!(is_present(&path))));
    output
}

fn starts_anew_without_a_map(media: &Media) -> Vec<Value> {
    let content = payload(2000, 1);
    let run = |damage: &str| {
        let open = || {
            let media = media.nested(damage);
            media.encrypts(Some(numbered_key(1, 1)));
            media
        };
        let first = open();
        let paths = first.files.paths(ID);
        let status = first.fetch(0..2000, started(2000, &content[..1000]));
        let first_nonce = nonce(&paths.partial);
        match damage {
            "missing" => fs::remove_file(paths.meta()).expect("map"),
            "corrupt" => fs::write(paths.meta(), [0xff; 7]).expect("map"),
            _ => {
                let file = OpenOptions::new().write(true).open(&paths.partial).expect("file");
                file.set_len(64 + 500).expect("shorter file");
            }
        }
        let second = open();
        let is_stored = second.window(ID, &(0..10))[1].is_some();
        let left = size(&paths.partial);
        let completed = second.fetch(0..2000, started(2000, &content));
        json!([is_stored, left, completed, status, first_nonce, nonce(&paths.complete), encoded(second.content(ID))])
    };
    ["missing", "corrupt", "stale"].map(run).into()
}

fn hides_files_without_a_provider(media: &Media) -> Vec<Value> {
    media.encrypts(Some(numbered_key(1, 1)));
    let content = payload(10_000, 1);
    media.store(ID, content.clone());
    let mut output = vec![signature(&media.path(ID))];
    media.set_key(None);
    media.files.encryption().set_encrypts_writes(false);
    output.extend(media.unreadable());
    media.store("after", content);
    output.extend([encoded(fs::read(media.path("after")).ok()), json!(is_present(&media.path(ID)))]);
    output
}

fn hides_files_after_a_relaunch(media: &Media) -> Vec<Value> {
    media.encrypts(Some(numbered_key(1, 1)));
    let content = payload(20_000, 1);
    media.store(ID, content.clone());
    Session::new(media, "partial").store(0, content[..100].to_vec());
    let paths = media.files.paths("partial");
    let partial = || encoded(fs::read(&paths.partial).ok());
    let mut output = vec![signature(&media.path(ID)), signature(&paths.partial)];
    let before = partial();
    let relaunched = Media::reopen(&media.root, false);
    output.extend(relaunched.unreadable());
    Session::new(&relaunched, "partial").store(100, content[100..200].to_vec());
    output.extend([before, partial(), json!(is_present(&paths.complete)), size(&media.path(ID))]);
    output
}

fn encrypts_whole_files(media: &Media) -> Vec<Value> {
    let folder = media.root.rsplit_once('/').expect("folder").0;
    let content = payload(3 * 1024 * 1024 + 5, 1);
    let take = |name: &str, arrival: Arrival| {
        let media = media.nested(name);
        media.encrypts(Some(numbered_key(1, 1)));
        let outcome = media.fetch(0..10, vec![arrival]);
        let copy = format!("p2a-ingest-{name}.bin");
        fs::write(format!("{folder}/{copy}"), media.content(ID).expect("content")).expect("copy");
        let is_staging = is_present(&format!("{}.mbtmp", media.path(ID)));
        (outcome, signature(&media.path(ID)), json!(media.files.file(ID).size), json!(copy), json!(is_staging))
    };
    let (moved_outcome, moved_signature, size, moved_copy, is_staging) = take("local", moved(media, &content));
    let source = json!(is_present(&media.path("download.tmp")));
    let file = temporary(&media.path("temporary"), &content);
    let (outcome, signature, _, copy, _) = take("temp", Arrival::Temporary(file));
    vec![moved_outcome, source, moved_signature, size, moved_copy, is_staging, outcome, signature, copy]
}

fn reopens_a_partial_file(media: &Media) -> Vec<Value> {
    let paths = media.files.paths(ID);
    let is_written = fs::write(&paths.partial, [0x7a; 100]).is_ok();
    let mut map = MediaMap::default();
    map.fill(0..40);
    map.write(&paths.meta()).expect("map");
    vec![json!(is_written), json!(media.stored_ranges(ID))]
}

fn tells_about_an_error(media: &Media) -> Vec<Value> {
    let mut session = Session::new(media, ID);
    session.watch_status(Some(10));
    let outcome = session.fetch(0..10, vec![Arrival::Failed]);
    let error = (outcome == "failed").then_some("generic");
    vec![json!(error.is_some()), json!(error), json!(session.log.take("status"))]
}

fn is_remote_after_an_error(media: &Media) -> Vec<Value> {
    let mut session = Session::new(media, ID);
    session.download("whole", None, Priority::Default);
    session.send(Arrival::Failed);
    let is_failed = session.log.take("whole") == ["error"];
    vec![json!(is_failed), json!(session.statuses(Some(10)))]
}

fn refuses_a_large_map(media: &Media) -> Vec<Value> {
    let path = media.path("map");
    let mut content = 0x7bac_1487_u32.to_le_bytes().to_vec();
    content.extend([0; 4]);
    content.extend((1_i32 << 27).to_le_bytes());
    content.extend([0; 8]);
    let is_written = fs::write(&path, content).is_ok();
    vec![json!(is_written), json!(MediaMap::read(&path).is_err().then_some("generic"))]
}

fn sizes(rows: &[Value]) -> Vec<&Value> {
    rows.iter().filter(|row| row.is_array()).map(|row| &row[1]).collect()
}

fn waits_for_a_whole_range(media: &Media) -> Vec<Value> {
    let mut session = Session::new(media, ID);
    session.watch_part("parts", PartRequest { range: Some(4..12), ..PartRequest::default() }, described);
    session.download("whole", None, Priority::Default);
    session.send(data(4, &[5, 6, 7, 8]));
    let mut rows = session.log.take("parts");
    let first = json!(sizes(&rows));
    session.send(data(8, &[9, 10, 11, 12]));
    rows.extend(session.log.take("parts"));
    rows.retain(Value::is_array);
    let last = rows.last().expect("part");
    vec![first, json!(sizes(&rows)), last[0].clone(), last[2].clone()]
}

fn finishes_both_kinds(media: &Media) -> Vec<Value> {
    let mut session = Session::new(media, ID);
    for (channel, is_incremental) in [("prefix", true), ("whole", false)] {
        session.watch_part(channel, PartRequest { is_incremental, ..PartRequest::default() }, described);
    }
    session.download("download", None, Priority::Default);
    session.send(data(0, &[1, 2]));
    session.send(Arrival::Data { offset: 2, data: vec![3, 4], is_last: true });
    let [prefix, whole] = ["prefix", "whole"].map(|channel| {
        let mut rows = session.log.take(channel);
        rows.retain(Value::is_array);
        rows
    });
    let last = |rows: &[Value], index: usize| rows.last().expect("part")[index].clone();
    vec![last(&prefix, 1), last(&prefix, 2), json!(sizes(&whole)), last(&whole, 2)]
}

fn waits_for_the_download(media: &Media) -> Vec<Value> {
    let mut session = Session::new(media, ID);
    let request = PartRequest { is_incremental: true, waits_for_loading: true, ..PartRequest::default() };
    session.watch_part("parts", request, described);
    let before = session.log.take("parts");
    session.download("download", None, Priority::Default);
    session.send(data(0, &[1, 2, 3]));
    vec![json!(before), json!(session.log.take("parts"))]
}

fn finishes_many_requests(media: &Media) -> Vec<Value> {
    vec![json!(list(&many(media, &[0; 3000])[0]).len())]
}

fn stops_with_its_owner(media: &Media) -> Vec<Value> {
    let mut owner = media.nested("owner");
    let partial = owner.files.paths(ID).partial;
    let mut session = Session::new(&owner, ID);
    session.download("part", Some(0..8), Priority::Default);
    let is_started = session.started() == 1;
    session.send(data(0, b"earl"));
    let before = size(&partial);
    let Session { log, sinks, watches, .. } = session;
    let weak = Arc::downgrade(&owner.files);
    owner.files = media.files.clone();
    wait_until(|| log.has("disposed"));
    let is_cancelled = log.has("disposed");
    sinks.lock().expect("sinks")[0].send(data(4, b"late"));
    drop(watches);
    vec![json!(is_started), before, json!(weak.upgrade().is_none()), json!(is_cancelled), size(&partial)]
}

fn reads_a_partial_file(media: &Media) -> Vec<Value> {
    media.encrypts(Some(numbered_key(1, 1)));
    Session::new(media, "partial").store(0, payload(4096, 7));
    let part = |range| optional(media.files.read("partial", range));
    vec![signature(&media.files.paths("partial").partial), part(0..4096), part(100..150)]
}

pub fn checks(name: &str) -> Option<fn(&Media) -> Vec<Value>> {
    Some(match name {
        "v2_moved_temp_file" => takes_a_temporary_file,
        "v2_moved_range_status_local" => tells_about_a_moved_file,
        "v2_moved_trailing_size_no_meta" => ignores_a_late_size,
        "v2_failed_move_error" => fails_without_a_file,
        "stale_active_download_cancel" => keeps_an_open_download,
        "stale_removed_downloads_again" => starts_after_a_sweep,
        "susp_resource_data_no_link" => links_nothing_suspended,
        "enc_plain_every_path" => reads_plain_files,
        "enc_writes_flag_off" => writes_plain_files,
        "enc_no_key_plain" => writes_plain_without_a_key,
        "enc_complete_round_trip" => reads_encrypted_files,
        "enc_unverifiable_never_deleted" => keeps_unreadable_files,
        "enc_unconfigured_magic_plain" => treats_a_signature_as_content,
        "enc_partial_rewrite_no_reuse" => never_reuses_a_key_stream,
        "enc_partial_kept_locked_nokey" => locks_a_partial_file,
        "enc_partial_out_of_order" => completes_out_of_order,
        "enc_legacy_plain_unverifiable_locked" => resumes_plain_and_locks_encrypted,
        "enc_discarded_map_fresh_iv" => starts_anew_without_a_map,
        "enc_clear_provider_no_cipher" => hides_files_without_a_provider,
        "enc_relaunch_no_provider" => hides_files_after_a_relaunch,
        "enc_ingest_moved_copied" => encrypts_whole_files,
        "v2_reopen_consistent" => reopens_a_partial_file,
        "v2_retry_status_live" => tells_about_an_error,
        "v2_retry_status_late" => is_remote_after_an_error,
        "filemap_overflow_count" => refuses_a_large_map,
        "inc_finite_range" => waits_for_a_whole_range,
        "inc_final_completes_both" => finishes_both_kinds,
        "inc_wait_suppresses_empty" => waits_for_the_download,
        "reentry_3000" => finishes_many_requests,
        "released_v2_stops_writes" => stops_with_its_owner,
        "content_partial_range" => reads_a_partial_file,
        _ => return None,
    })
}

pub fn cache_edges(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::open(directory, "mediaedge", false);
    if op[2] == true {
        media.protect(38, 6, true);
    }
    let data = bytes(&op[3]);
    let file = temporary(&format!("{directory}/edge-temp"), &data);
    let source = file.path().to_owned();
    let permit = media.files.permit("edge").expect("permit");
    let row = |path: String| {
        let reader = reader(media.files.encryption(), &path).expect("file");
        let name = path.strip_prefix(&media.root).expect("name");
        json!([name, reader.is_encrypted(), optional(reader.read_all())])
    };
    let tiny = media.files.store_representation(&permit, "tiny", Lifetime::Short, data).expect("stored");
    let large = media.files.move_representation(&permit, "large", Lifetime::General, file).expect("moved");
    vec![row(tiny), row(large), json!(is_present(&source))]
}

pub fn unavailable(root: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::reopen(root, false);
    let paths = media.files.paths("audit");
    symlink(format!("{}.missing", paths.complete), &paths.complete).expect("link");
    let window = || {
        let (part, is_complete) = Session::new(&media, "audit").part(0..2);
        json!([part.expect("part")[3], is_complete])
    };
    let mut output = vec![window()];
    media.protect(42, 42, true);
    output.push(window());
    fs::remove_file(&paths.complete).expect("file");
    let read = |range| media.files.read("audit", range).filter(|content| !content.is_empty());
    let mut map = MediaMap::default();
    map.fill(0..4);
    map.write(&paths.meta()).expect("map");
    output.push(json!(read(0..1).is_none()));
    fs::write(&paths.partial, bytes(&op[2])).expect("file");
    output.push(json!(read(1..1).is_none()));
    let byte = read(1..2).expect("byte");
    output.extend([json!(byte.len()), json!(byte[0])]);
    media.store("audit", bytes(&op[2]));
    media.set_key(None);
    output.push(json!(read(1..2).is_none()));
    output
}

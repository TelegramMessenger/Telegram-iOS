use std::collections::HashMap;
use std::fs;
use std::os::unix::fs::symlink;
use std::sync::mpsc::{channel, Receiver, TryRecvError};
use std::sync::Arc;
use std::time::Duration;

use postbox_core::media_box::{Lifetime, MediaFile};
use postbox_core::media_files::{MediaEncryption, MediaReader, Opened};
use postbox_core::metadata::MediaEncryptionKey;
use postbox_core::representations::{Event, Maker, Part, PartSink, Place, Request, Watch};
use postbox_core::temporary_files::{TemporaryFile, TemporaryFiles};
use serde_json::{json, Value};

use crate::media_box::{is_present, lifetime, wait_until, Media, ORDINARY, PATIENCE, SECRET};
use crate::media_contents::{numbered_key, optional, raw};
use crate::media_files::payload;
use crate::{bytes, hex, media_index, text, unsupported};

pub struct Seen {
    file: MediaFile,
    content: Option<Vec<u8>>,
    is_encrypted: bool,
}

pub struct Stream {
    watch: Option<Watch>,
    seen: Receiver<Option<Seen>>,
}

struct Source {
    sinks: Receiver<PartSink>,
    ended: Receiver<()>,
}

#[derive(Default)]
struct Previews {
    streams: HashMap<String, Stream>,
    sinks: Vec<PartSink>,
    running: Vec<(usize, Receiver<()>)>,
}

pub fn representation(id: &str, name: &str) -> Place {
    Place::Representation { id: id.to_owned(), name: name.to_owned(), lifetime: Lifetime::General }
}

pub fn reader(encryption: &MediaEncryption, path: &str) -> Option<MediaReader> {
    match encryption.open(path) {
        Opened::Reader(reader) => Some(reader),
        Opened::Missing | Opened::Unavailable => None,
    }
}

fn source() -> (Maker, Source) {
    let (started, sinks) = channel();
    let (making, ended) = channel();
    let maker = Box::new(move |sink| {
        let _ = started.send(sink);
        Box::new(making) as _
    });
    (maker, Source { sinks, ended })
}

fn is_running(ended: &Receiver<()>) -> bool {
    ended.try_recv() == Err(TryRecvError::Empty)
}

fn short(seen: Seen) -> Value {
    let Seen { file, content, .. } = seen;
    json!([file.is_complete, file.size, optional(content.filter(|_| file.size > 0))])
}

pub fn temporary(directory: &str, data: &[u8]) -> TemporaryFile {
    let file = TemporaryFiles::new(directory, "fixture", 1).file("input.bin");
    fs::write(file.path(), data).expect("temporary file");
    file
}

impl Source {
    fn sink(&self) -> PartSink {
        self.sinks.recv_timeout(PATIENCE).expect("started")
    }
}

impl Stream {
    fn rows(&self, describe: impl Fn(Seen) -> Value) -> Vec<Value> {
        self.seen.try_iter().map(|seen| seen.map_or_else(|| json!("done"), &describe)).collect()
    }

    fn last(self) -> Seen {
        self.seen.try_iter().flatten().last().expect("file")
    }
}

impl Media {
    pub fn protect(&self, id: u32, byte: u8, encrypts: bool) {
        self.set_key(Some(MediaEncryptionKey { id, key: [byte; 32] }));
        self.files.encryption().set_encrypts_writes(encrypts);
    }

    pub fn set_key(&self, key: Option<MediaEncryptionKey>) {
        self.files.encryption().set_key_provider(key.map(|key| Arc::new(move || Some(key.clone())) as _));
    }

    fn stream(&self, place: Place, extension: Option<&str>, is_complete_only: bool, maker: Option<Maker>) -> Stream {
        let (sender, seen) = channel();
        let encryption = self.files.encryption().clone();
        let notify = move |event| {
            let _ = sender.send(match event {
                Event::Finished => None,
                Event::File(file) => {
                    let reader = reader(&encryption, &file.path);
                    let is_encrypted = reader.as_ref().is_some_and(|reader| reader.is_encrypted());
                    Some(Seen { file, content: reader.and_then(|reader| reader.read_all()), is_encrypted })
                }
            });
        };
        let request = Request { place, extension: extension.map(str::to_owned), is_complete_only };
        let watch = self.files.representation(request, maker, notify);
        self.files.finish_writes();
        Stream { watch, seen }
    }

    fn open_stream(&self, place: Place, is_complete_only: bool) -> (Stream, Source) {
        let (maker, source) = source();
        (self.stream(place, None, is_complete_only, Some(maker)), source)
    }

    pub fn cached(&self, place: Place, extension: Option<&str>) -> Seen {
        self.stream(place, extension, true, None).last()
    }

    fn send(&self, sink: &PartSink, part: Part) {
        sink.send(part);
        self.files.finish_writes();
    }

    pub fn play(
        &self,
        place: Place,
        extension: Option<&str>,
        is_complete_only: bool,
        parts: Option<Vec<Part>>,
    ) -> (usize, Stream) {
        let (maker, source) = source();
        let stream = self.stream(place, extension, is_complete_only, parts.is_some().then_some(maker));
        let sink = source.sinks.try_recv().ok();
        if let Some(sink) = &sink {
            parts.into_iter().flatten().for_each(|part| self.send(sink, part));
        }
        (usize::from(sink.is_some()), stream)
    }

    pub fn stored_representation(&self, id: &str, name: &str, lifetime: Lifetime) -> Vec<Value> {
        let Seen { file, content, .. } =
            self.cached(Place::Representation { id: id.to_owned(), name: name.to_owned(), lifetime }, None);
        vec![json!(file.is_complete), json!(0), json!(file.size), optional(content)]
    }

    pub fn previews(&self, actions: &[Value]) -> Vec<Value> {
        let mut previews = Previews::default();
        let mut output = Vec::new();
        for action in actions {
            let name = text(&action[0]);
            let part = match name {
                "append" => Part::Data(bytes(&action[1])),
                "clear" => Part::Reset,
                "finish" => Part::Done,
                "previewFile" => {
                    let path = self.path("fixture-transfer");
                    fs::write(&path, bytes(&action[1])).expect("file");
                    Part::Path(path)
                }
                "preview" => {
                    let (maker, source) = source();
                    let place = representation("probe-fetch", "preview");
                    let stream = self.stream(place, action[3].as_str(), action[2] == true, Some(maker));
                    previews.streams.insert(text(&action[1]).to_owned(), stream);
                    if let Ok(sink) = source.sinks.try_recv() {
                        previews.running.push((previews.sinks.len(), source.ended));
                        previews.sinks.push(sink);
                    }
                    continue;
                }
                "stop" => {
                    previews.streams.get_mut(text(&action[1])).expect("stream").watch = None;
                    self.files.finish_writes();
                    continue;
                }
                "events" if action[1] == "previewDisposed" => {
                    let ended = previews.running.extract_if(.., |(_, ended)| !is_running(ended));
                    output.push(ended.map(|(index, _)| json!(index)).collect());
                    continue;
                }
                "events" => {
                    output.push(json!(previews.streams[text(&action[1])].rows(short)));
                    continue;
                }
                "counts" => {
                    output.push(json!([0, previews.sinks.len()]));
                    continue;
                }
                name => unsupported(name),
            };
            self.send(previews.sinks.last().expect("preview"), part);
            if name == "previewFile" {
                output.push(json!(is_present(&self.path("fixture-transfer"))));
            }
        }
        output
    }

    fn relative(&self, path: &str) -> Value {
        json!(path.strip_prefix(&self.path("")).expect("path in the folder"))
    }

    fn row(&self, seen: Seen) -> Value {
        let Seen { file, content, .. } = seen;
        json!([self.relative(&file.path), file.is_complete, 0, file.size, optional(content)])
    }
}

pub fn cache(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::open(directory, "cache-probe", false);
    let temporary = |data: &Value| temporary(&format!("{directory}/cache-temp"), &bytes(data));
    let answer = |(calls, stream): (usize, Stream)| {
        let rows = stream.seen.try_iter().flatten().map(|seen| media.row(seen));
        vec![json!(calls), rows.collect()]
    };
    let place =
        || Place::Representation { id: text(&op[2]).into(), name: text(&op[3]).into(), lifetime: lifetime(&op[4]) };
    match text(&op[1]) {
        "custom" => {
            let name = text(&op[2]).to_owned();
            let place = match op[3].as_str() {
                Some(id) => Place::Representation { id: id.to_owned(), name, lifetime: lifetime(&op[4]) },
                None => Place::Whole { id: name },
            };
            let part = |row: &Value| match text(&row[0]) {
                "data" => Part::Data(bytes(&row[1])),
                "reset" => Part::Reset,
                "done" => Part::Done,
                name => unsupported(name),
            };
            let parts = op[7].as_array().map(|rows| rows.iter().map(part).collect());
            answer(media.play(place, op[5].as_str(), op[6] == true, parts))
        }
        "store" => {
            media.represent(text(&op[2]), text(&op[3]), lifetime(&op[4]), bytes(&op[5]));
            Vec::new()
        }
        "store-temp" => {
            let file = temporary(&op[5]);
            let source = file.path().to_owned();
            let permit = media.files.permit(text(&op[2])).expect("permit");
            let path = media.files.move_representation(&permit, text(&op[3]), lifetime(&op[4]), file);
            vec![media.relative(&path.expect("path")), json!(is_present(&source))]
        }
        "fetch-temp" => {
            let parts = vec![Part::Temporary(temporary(&op[5]))];
            answer(media.play(place(), op[6].as_str(), true, Some(parts)))
        }
        "read" => media.row(media.cached(place(), op[5].as_str())).as_array().cloned().expect("row"),
        "cache-index" => {
            let found = media.files.cache_index().wait(|index| {
                let index = index.as_ref().expect("index");
                (index.page(None, 100).expect("page").0, index.total_size())
            });
            let (ids, size) = found.expect("index");
            let folder = media.path("");
            let relative = ids.into_iter().map(|id| id[folder.len()..].to_vec()).collect();
            vec![media_index::names(relative), json!(size)]
        }
        name => unsupported(name),
    }
}

pub fn gap_media(directory: &str, op: &[Value]) -> Media {
    let media = Media::open(directory, "gap-media", false);
    media.protect(92, 18, op[2] == true);
    media
}

pub fn shared(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = gap_media(directory, op);
    let data = bytes(&op[3]);
    let place = || representation("gap", "v");
    let (mut first, source) = media.open_stream(place(), false);
    let sink = source.sink();
    media.send(&sink, Part::Data(data[..2].to_vec()));
    let (mut second, unused) = media.open_stream(place(), false);
    let close = |stream: &mut Stream| {
        stream.watch = None;
        media.files.finish_writes();
        json!(is_running(&source.ended))
    };
    let mut open = vec![close(&mut first)];
    let method = text(&op[4]);
    match method {
        "cancel" => {}
        "file" => media.send(&sink, Part::Temporary(temporary(directory, &data))),
        _ => {
            let path = format!("{directory}/gap-source");
            fs::write(&path, &data).expect("file");
            media.send(&sink, Part::Path(path));
        }
    }
    open.push(close(&mut second));
    let starts = 1 + unused.sinks.try_iter().count();
    let mut output = vec![json!(starts), json!([first.rows(short), second.rows(short)])];
    output.extend(open);
    if method != "cancel" {
        let hit = media.cached(place(), Some("png"));
        let suffix = &hit.file.path[hit.file.path.len() - 4..];
        let content = optional(media.cached(place(), None).content);
        output.push(json!([hit.file.is_complete, suffix, hit.is_encrypted, content]));
    }
    output
}

pub fn discarded(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = gap_media(directory, op);
    let data = bytes(&op[3]);
    let (stream, source) = media.open_stream(representation("gap", "v"), false);
    let sink = source.sink();
    let path = format!("{directory}/discard.bin");
    fs::write(&path, &data).expect("file");
    let file = temporary(directory, &data);
    media.while_blocked(|| {
        [Part::Path(path.clone()), Part::Temporary(file), Part::Data(data)]
            .into_iter()
            .for_each(|part| sink.send(part));
        media.files.suspend(["gap"]);
    });
    let cached = media.files.representation_paths("gap", "v", Lifetime::General).complete;
    vec![json!(stream.rows(|seen| json!(seen.file.size))), json!([path, cached].map(|path| is_present(&path)))]
}

pub fn released(directory: &str, op: &[Value]) -> Vec<Value> {
    let mut media = Media::open(directory, "release", false);
    let cached = media.files.representation_paths("gap", "v", Lifetime::General).complete;
    let path = format!("{directory}/queued-source");
    fs::write(&path, bytes(&op[3])).expect("file");
    let (mut stream, source) = media.open_stream(representation("gap", "v"), false);
    let sink = source.sink();
    let weak = Arc::downgrade(&media.files);
    let (started, has_started) = channel();
    let (release, is_released) = channel::<()>();
    media.files.later(move |_| {
        let _ = started.send(());
        let _ = is_released.recv_timeout(PATIENCE);
    });
    has_started.recv_timeout(PATIENCE).expect("blocked files");
    media.files = Media::open(directory, "next", false).files.clone();
    let is_retained = weak.upgrade().is_some();
    if op[2] == true {
        stream.watch = None;
    }
    sink.send(Part::Path(path.clone()));
    let _ = release.send(());
    wait_until(|| weak.strong_count() == 0);
    let updates = stream.rows(|seen| json!([seen.file.is_complete, seen.file.size]));
    vec![json!(is_retained), json!(weak.upgrade().is_some()), json!(updates), json!([raw(&path), raw(&cached)])]
}

pub fn appended(root: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::reopen(root, false);
    let key = MediaEncryptionKey { id: 31, key: [31; 32] };
    let is_protected = op[1] == "protected-append";
    if is_protected {
        media.protect(31, 31, true);
    }
    let (_stream, source) = media.open_stream(representation("audit", "stream"), false);
    let sink = source.sink();
    media.send(&sink, Part::Data(bytes(&op[2])));
    let replay = media.open_stream(representation("audit", "stream"), false).0.last();
    let path = &replay.file.path;
    let mut output = vec![json!(replay.file.size), optional(replay.content)];
    if is_protected {
        output.push(raw(path));
        for (key, byte) in [(None, 0xaa), (Some(MediaEncryptionKey { id: 32, key: [32; 32] }), 0xbb)] {
            media.set_key(key);
            media.send(&sink, Part::Data(vec![byte]));
            output.push(raw(path));
        }
    }
    media.set_key(Some(key));
    media.files.encryption().set_encrypts_writes(true);
    media.send(&sink, Part::Data(vec![0xcc]));
    media.send(&sink, Part::Done);
    let is_encrypted = media.contents.reader(path).is_some_and(|reader| reader.is_encrypted());
    output.extend([json!(is_encrypted), optional(media.contents.read(path))]);
    output
}

pub fn protected(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::open(directory, "extra-media", false);
    if op[2] == true {
        media.protect(91, 31, true);
    }
    let data = bytes(&op[3]);
    let row = |seen: Seen| json!([seen.file.is_complete, seen.file.size, seen.is_encrypted, optional(seen.content)]);
    let place = || representation("fixture", "preview");
    let parts = vec![Part::Data(data[..2].to_vec()), Part::Data(data[2..].to_vec()), Part::Done];
    let (_, stream) = media.play(place(), None, false, Some(parts));
    let mut output: Vec<_> = stream.seen.try_iter().flatten().map(row).collect();
    output.push(row(media.cached(place(), Some("jpg"))));
    output
}

pub fn blocked_partial(root: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::reopen(root, false);
    let data = bytes(&op[2]);
    let paths = media.files.paths("blocked");
    let unavailable = media.path("absent/child");
    symlink(&unavailable, &paths.partial).expect("link");
    media.protect(27, 27, true);
    let (stream, source) = media.open_stream(Place::Whole { id: "blocked".to_owned() }, false);
    let sink = source.sink();
    media.send(&sink, Part::Data(data.clone()));
    let target = fs::read_link(&paths.partial).expect("link");
    let blocked = json!([target.to_str(), unavailable, is_present(&paths.complete)]);
    fs::remove_file(&paths.partial).expect("link");
    media.send(&sink, Part::Data(data));
    media.send(&sink, Part::Done);
    let (files, finished): (Vec<_>, Vec<_>) = stream.seen.try_iter().partition(Option::is_some);
    let files: Vec<_> = files.into_iter().flatten().collect();
    let content = files.last().filter(|seen| seen.file.is_complete).and_then(|seen| seen.content.clone());
    let sizes: Vec<_> = files.iter().map(|seen| seen.file.size).collect();
    vec![blocked, json!(sizes), json!(!finished.is_empty()), optional(content)]
}

impl Media {
    fn secret_files(&self) -> Vec<Value> {
        let paths = self.files.representation_paths(SECRET, "thumbnail", Lifetime::General);
        vec![json!(is_present(&paths.partial)), json!(is_present(&paths.complete))]
    }
}

fn thumbnail(id: &str) -> Place {
    representation(id, "thumbnail")
}

fn late_parts(data: &str) -> [Part; 2] {
    [Part::Data(data.into()), Part::Done]
}

fn leaves_no_partial(media: &Media) -> Vec<Value> {
    let (_stream, source) = media.open_stream(thumbnail(SECRET), true);
    let sink = source.sink();
    media.files.suspend([SECRET]);
    media.files.finish_writes();
    late_parts("late secret").into_iter().for_each(|part| media.send(&sink, part));
    let outcome = if is_running(&source.ended) { "timedOut" } else { "success" };
    [json!(outcome)].into_iter().chain(media.secret_files()).collect()
}

fn drops_queued_parts(media: &Media) -> Vec<Value> {
    let (_stream, source) = media.open_stream(thumbnail(SECRET), true);
    let sink = source.sink();
    media.while_blocked(|| {
        late_parts("late secret").into_iter().for_each(|part| sink.send(part));
        media.files.suspend([SECRET]);
        media.files.resume(SECRET);
    });
    media.secret_files()
}

fn drops_a_queued_file(media: &Media) -> Vec<Value> {
    let (_stream, source) = media.open_stream(thumbnail(SECRET), true);
    let sink = source.sink();
    let path = media.path("temporary-thumbnail");
    fs::write(&path, "private thumbnail").expect("file");
    media.while_blocked(|| {
        sink.send(Part::Path(path.clone()));
        media.files.suspend([SECRET]);
    });
    vec![json!(is_present(&path)), media.secret_files().remove(1)]
}

fn keeps_making_others(media: &Media) -> Vec<Value> {
    let [secret, other] = [SECRET, ORDINARY].map(|id| media.open_stream(thumbnail(id), true));
    media.files.suspend([SECRET]);
    media.files.finish_writes();
    media.send(&secret.1.sink(), Part::Data("private".into()));
    let sink = other.1.sink();
    late_parts("ordinary").into_iter().for_each(|part| media.send(&sink, part));
    let cached = media.files.representation_paths(ORDINARY, "thumbnail", Lifetime::General).complete;
    vec![media.secret_files().remove(0), json!(fs::read_to_string(cached).unwrap_or_default())]
}

fn starts_again(media: &Media) -> Vec<Value> {
    let parts = || Some(vec![Part::Data("new".into())]);
    media.files.suspend([SECRET]);
    let (suspended, blocked) = media.play(thumbnail(SECRET), None, true, parts());
    let is_finished = matches!(blocked.seen.recv_timeout(Duration::ZERO), Ok(None));
    media.files.resume(SECRET);
    let (resumed, _active) = media.play(thumbnail(SECRET), None, false, parts());
    let partial = media.files.representation_paths(SECRET, "thumbnail", Lifetime::General).partial;
    let content = fs::read_to_string(partial).unwrap_or_default();
    vec![json!(is_finished), json!(suspended), json!(suspended + resumed), json!(content)]
}

fn protects_every_file(media: &Media) -> Vec<Value> {
    media.set_key(Some(numbered_key(1, 1)));
    media.files.encryption().set_encrypts_writes(true);
    let data = payload(50_000, 1);
    let header = |path: &str| json!(fs::read(path).ok().map(|content| hex(&content[..8])));
    let read = |path: &str| json!(media.contents.read(path).map(|content| base64(&content)));
    let stored = media.represent("res", "data-repr", Lifetime::General, data.clone()).expect("path");
    let mut output = vec![header(&stored), read(&stored)];
    let path = media.path("repr-temp");
    fs::write(&path, &data).expect("file");
    let streamed = vec![Part::Data(data[..20_000].to_vec()), Part::Data(data[20_000..].to_vec()), Part::Done];
    for (name, parts) in [("temp", vec![Part::Path(path)]), ("streamed", streamed)] {
        let made = media.play(representation("res", name), None, true, Some(parts)).1.last().file;
        let cached = media.cached(representation("res", name), None).file.size;
        output.push(json!([made.size, header(&made.path), read(&made.path), cached]));
    }
    media.store("from", data);
    media.between("copy", "from", "copied");
    media.between("move", "from", "moved");
    output.push(json!(is_present(&media.path("from"))));
    for id in ["copied", "moved"] {
        output.extend([json!(media.files.file(id).size), read(&media.path(id))]);
    }
    media.purge("moved", false);
    output.push(json!(is_present(&media.path("moved"))));
    output
}

pub fn checks(name: &str) -> Option<fn(&Media) -> Vec<Value>> {
    Some(match name {
        "susp_async_repr_no_partial" => leaves_no_partial,
        "susp_drops_queued_repr" | "susp_custom_repr_old_gen" => drops_queued_parts,
        "susp_queued_temp_repr_discarded" => drops_a_queued_file,
        "susp_one_no_cancel_other_repr" => keeps_making_others,
        "susp_new_fetch_restart" => starts_again,
        "enc_repr_copy_move_purge" => protects_every_file,
        _ => return None,
    })
}

pub fn base64(data: &[u8]) -> String {
    const DIGITS: &[u8] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let group = |chunk: &[u8]| {
        let bits = (0..3).fold(0, |bits, index| bits << 8 | u32::from(chunk.get(index).copied().unwrap_or(0)));
        let digit = move |index: u32| char::from(DIGITS[(bits >> (18 - 6 * index) & 63) as usize]);
        (0..4).map(digit).take(chunk.len() + 1).chain("==".chars().take(3 - chunk.len())).collect::<String>()
    };
    data.chunks(3).map(group).collect()
}

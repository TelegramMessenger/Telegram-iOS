use std::collections::{BTreeMap, BTreeSet};
use std::fs;
use std::io;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use postbox_core::cached_media::{CachedEvent, CachedPart, MakeId};
use postbox_core::media_access::AccessTicket;
use postbox_core::media_box::MediaBox;
use postbox_core::media_cipher::{MediaEncryption, MediaKey};
use postbox_core::media_cleanup::{clean, Limits, PURGE_JOURNAL};
use postbox_core::media_file::{
    FetchId, FetchPriority, FetchResult, FileData, FileEvent, FileStatus, MediaFile, RequestId,
};
use postbox_core::media_folder::{CacheKind, CachedContent, MediaFolder};
use postbox_core::purge_journal::PurgeJournal;
use postbox_core::storage_box::MediaReference;
use serde_json::{json, Value};

use crate::cached::{self, query};
use crate::content::{new_folder, put, read};
use crate::files::set_time;
use crate::media::{encode, pairs};
use crate::sweep::{seed, CUTOFF};
use crate::{bytes, hex, int, list, long, text, unsupported};

pub type Work = Box<dyn FnOnce(&mut MediaBox)>;

pub struct MediaProbe {
    pub media: MediaBox,
}

pub fn kind(is_short_lived: &Value) -> CacheKind {
    if *is_short_lived == true {
        CacheKind::ShortLived
    } else {
        CacheKind::General
    }
}

fn removals<'a>(names: impl ExactSizeIterator<Item = &'a str>, mut remove: impl FnMut(&str)) -> Vec<Value> {
    let count = names.len();
    let mut progress = Vec::new();
    for (index, name) in names.enumerate() {
        remove(name);
        progress.push((index + 1) as f64 / count as f64);
    }
    progress.push(1.0);
    progress.into_iter().map(|part| if part == 1.0 { json!(1) } else { json!(part) }).collect()
}

fn refused() -> io::Error {
    io::ErrorKind::PermissionDenied.into()
}

pub fn key(id: u32, fill: u8) -> MediaEncryption {
    MediaEncryption::new(move || Some(MediaKey { id, key: [fill; 32] }), true)
}

pub fn queued(ticket: Option<AccessTicket>, work: impl FnOnce(&mut MediaBox, &AccessTicket) + 'static) -> Work {
    Box::new(move |media| {
        if let Some(ticket) = ticket {
            work(media, &ticket);
        }
    })
}

impl MediaProbe {
    pub fn open(path: &str, is_main_process: bool, encryption: MediaEncryption) -> Self {
        let (mut media, purge) = MediaBox::open(path, is_main_process, encryption).expect("media box");
        media.purge(&purge);
        Self { media }
    }

    pub fn folder(&self) -> &Arc<MediaFolder> {
        self.media.folder()
    }

    pub fn store(&self, id: &str, bytes: &[u8]) -> io::Result<()> {
        let ticket = self.folder().ticket(id).ok_or_else(refused)?;
        self.folder().store(&ticket, bytes)
    }

    pub fn store_range(&mut self, id: &str, offset: i64, bytes: &[u8]) {
        if let Some(ticket) = self.folder().ticket(id) {
            self.media.store_range(&ticket, offset, bytes).expect("a part");
            self.media.take_events().expect("events");
        }
    }

    pub fn store_cached(
        &mut self,
        id: &str,
        variant: &str,
        kind: CacheKind,
        content: CachedContent,
    ) -> Option<PathBuf> {
        let ticket = self.folder().ticket(id)?;
        self.media.store_cached(&ticket, variant, kind, content).expect("cached storage").ok()
    }

    pub fn purge_ids(&mut self, ids: &[&str], scans_folders: bool) -> BTreeSet<String> {
        let purge = self.folder().begin_purge(&ids.iter().map(|id| id.to_string()).collect(), scans_folders);
        self.media.purge(&purge)
    }

    pub fn request(&mut self, id: &str, request: impl FnOnce(&mut MediaFile) -> RequestId) -> Vec<FileEvent> {
        let Some(file) = self.media.file(id) else { return Vec::new() };
        let request = request(file);
        let events = self.media.take_events().expect("events");
        if let Some(file) = self.media.file(id) {
            file.cancel(request);
        }
        self.media.take_events().expect("events");
        events.into_iter().map(|(_, event)| event).collect()
    }

    pub fn data(&mut self, id: &str, start: i64, end: i64) -> FileData {
        let events = self.request(id, |file| file.data(start..end, false, false));
        let data = events.into_iter().find_map(|event| match event {
            FileEvent::Data(_, data) => Some(data),
            _ => None,
        });
        data.expect("data")
    }

    pub fn read(&self, data: &FileData) -> Option<Vec<u8>> {
        let reader = self.folder().encryption().open(&data.path).ok()?;
        reader.read(data.offset as u64, data.size as u64)
    }

    pub fn ranges(&mut self, id: &str) -> Vec<Value> {
        let events = self.request(id, MediaFile::ranges);
        let ranges = events.iter().find_map(|event| match event {
            FileEvent::Ranges(_, ranges) => Some(pairs(ranges)),
            _ => None,
        });
        list(&ranges.expect("ranges")).to_vec()
    }

    pub fn status(&mut self, id: &str, size: Option<i64>) -> FileStatus {
        let events = self.request(id, |file| file.status(size));
        let status = events.iter().find_map(|event| match event {
            FileEvent::Status(_, status) => Some(*status),
            _ => None,
        });
        status.expect("a status")
    }

    fn fetch_whole(&mut self, id: &str, payload: &[u8]) -> Vec<Value> {
        let source = if self.folder().files(id).complete.exists() { "local" } else { "remote" };
        self.media.fetch(id, None, MediaReference::NONE, 0).expect("storage");
        let mut calls = Vec::new();
        loop {
            let events = self.media.take_events().expect("events");
            for (id, event) in &events {
                match event {
                    FileEvent::Fetch(fetch, _) => {
                        calls.push(id.clone());
                        let result = FetchResult::Part { offset: 0, data: payload, is_last: true };
                        self.media.file(id).expect("file").receive(*fetch, &result);
                    }
                    FileEvent::Done(_) => return vec![json!(source), json!(calls)],
                    FileEvent::Failed(_) => return vec![json!("error"), json!(calls)],
                    _ => {}
                }
            }
            assert!(!events.is_empty(), "the fetch ends");
        }
    }

    fn open_ids(&mut self) -> Value {
        self.media.take_events().expect("events");
        json!(self.media.open_files().collect::<Vec<_>>())
    }

    fn context_ids(&mut self, ids: &[Value]) -> Vec<Value> {
        let before = self.open_ids();
        let mut open = |id: &Value| (text(id).to_owned(), self.media.file(text(id)).expect("file").ranges());
        let requests: Vec<_> = ids.iter().map(&mut open).collect();
        let opened = self.open_ids();
        let mut cancel = |requests: &[(String, RequestId)]| {
            for (id, request) in requests {
                self.media.file(id).expect("file").cancel(*request);
            }
            self.open_ids()
        };
        let (retained, closed) = (cancel(&requests[..1]), cancel(&requests[1..]));
        vec![before, opened.clone(), retained, closed, opened]
    }

    fn cached_state(&mut self, paths: &[PathBuf]) -> Value {
        let items = self.media.cached_storage.all().expect("items");
        let is_indexed = |path: &Path| items.iter().any(|(id, _)| id == path.as_os_str().as_encoded_bytes());
        let state = |path: &PathBuf| json!([fs::read(path).ok().map(|bytes| hex(&bytes)), is_indexed(path)]);
        paths.iter().map(state).collect()
    }

    fn store_times(&mut self, op: &[Value]) -> Vec<Value> {
        let now = SystemTime::now();
        let store = |row: &Value| {
            let row = list(row);
            let content = bytes(&row[4]);
            let content = CachedContent::Bytes(&content);
            let path = self.store_cached(text(&row[0]), text(&row[1]), kind(&row[2]), content).expect("cached file");
            set_time(&path, now - Duration::from_secs(long(&row[3]) as u64));
            path
        };
        let paths: Vec<_> = list(&op[5]).iter().map(store).collect();
        let before = self.cached_state(&paths);
        let limits = Limits { general_seconds: int(&op[2]), short_lived_seconds: int(&op[3]), gigabytes: int(&op[4]) };
        let now = now.duration_since(UNIX_EPOCH).expect("the current time").as_secs() as i64;
        let removed = clean(&self.media.folder().cleanup_folders(), limits, now, &|| false);
        self.media.forget(&removed).expect("storage");
        vec![before, self.cached_state(&paths)]
    }

    pub fn run(&mut self, op: &[Value]) -> Vec<Value> {
        let id = op.get(2).and_then(Value::as_str).map(|name| hex(name.as_bytes())).unwrap_or_default();
        match text(&op[1]) {
            "contextIds" => return self.context_ids(list(&op[3])),
            "setMaxStoreTimes" => return self.store_times(op),
            "put" => self.store(&id, &bytes(&op[3])).expect("file"),
            "read" => {
                let data = self.data(&id, 0, i64::MAX);
                let content = data.is_complete.then(|| self.read(&data)).flatten().map(|bytes| hex(&bytes));
                return vec![json!(data.is_complete), json!(data.offset), json!(data.size), json!(content)];
            }
            "part" => self.store_range(&id, long(&op[3]), &bytes(&op[4])),
            "ranges" => return self.ranges(&id),
            "slice" => {
                let (start, end) = (long(&op[4]), long(&op[5]));
                let is_stored = self.folder().is_stored(&id, &(start..end));
                let data = self.data(&id, start, end);
                let content = data.is_complete.then(|| self.read(&data)).flatten().unwrap_or_default();
                return vec![json!(is_stored), json!(data.is_complete), json!(hex(&content))];
            }
            "fetch" => return self.fetch_whole(&id, &bytes(&op[3])),
            "cache" => {
                let content = bytes(&op[5]);
                let path = self.store_cached(&id, text(&op[3]), kind(&op[4]), CachedContent::Bytes(&content));
                let path = path.expect("cached file");
                return vec![json!(path)];
            }
            "representation" => {
                let path = self.folder().cached(&id, text(&op[3]), kind(&op[4]));
                let content = read(self.folder().encryption(), &path);
                let size = content.as_str().map_or(0, |content| content.len() / 2);
                return vec![json!(!content.is_null()), json!(0), json!(size), content];
            }
            "remove" => {
                if op[3] == true {
                    self.media.keep(&id);
                }
                let is_removed = self.media.remove(&id, op[4] == true);
                if op[3] == true {
                    self.media.release(&id);
                }
                self.media.take_events().expect("events");
                return is_removed.then(|| json!(id)).into_iter().collect();
            }
            name @ ("copy" | "move") => {
                let tickets = [&id, &hex(text(&op[3]).as_bytes())].map(|id| self.folder().ticket(id).expect("ticket"));
                let [source, target] = &tickets;
                let folder = self.folder();
                let result =
                    if name == "copy" { folder.copy_to(source, target) } else { folder.move_to(source, target) };
                result.expect("files");
            }
            name => unsupported(&format!("media {name}")),
        }
        Vec::new()
    }

    fn purge_queue(&mut self, actions: &[Value]) -> Vec<Value> {
        let mut queue: Vec<Work> = Vec::new();
        let log = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
        for action in actions {
            let action = list(action);
            let id = format!("queued-{}", long(&action[1]));
            let ticket = self.folder().ticket(&id);
            match text(&action[0]) {
                "write" if action[3] == true => self.store(&id, &bytes(&action[2])).expect("file"),
                "write" => {
                    let content = bytes(&action[2]);
                    queue.push(queued(ticket, move |media, ticket| {
                        let _ = media.folder().store(ticket, &content);
                    }));
                }
                "cache" => {
                    let (content, log) = (bytes(&action[2]), log.clone());
                    queue.push(queued(ticket, move |media, ticket| {
                        let content = CachedContent::Bytes(&content);
                        let result = media.store_cached(ticket, "p", CacheKind::General, content);
                        log.borrow_mut().push(result.expect("cached storage").is_ok());
                    }));
                }
                "suspend" => {
                    let ids = BTreeSet::from([id]);
                    self.folder().suspend(&ids);
                    queue.push(Box::new(move |media| media.close(&ids)));
                }
                "resume" => self.folder().resume(&id),
                "purge" => {
                    let purge = self.folder().begin_purge(&BTreeSet::from([id]), false);
                    queue.push(Box::new(move |media| drop(media.purge(&purge))));
                }
                name => unsupported(&format!("purge queue {name}")),
            }
        }
        queue.into_iter().for_each(|work| work(&mut self.media));
        let log = log.take();
        vec![json!(log)]
    }

    pub fn remove_stale(&mut self, older_than: i64) -> usize {
        let ids = self.folder().stale_partials(older_than);
        ids.iter().filter(|id| self.media.remove_stale_partial(id, older_than)).count()
    }

    pub fn purge(&mut self, op: &[Value]) -> Vec<Value> {
        if op[1] == "queue" {
            return self.purge_queue(&op[2..]);
        }
        let root = self.folder().path().to_owned();
        let mut reads = Vec::new();
        let mut open = BTreeMap::new();
        for action in &op[2..] {
            let action = list(action);
            let path = |index: usize| root.join(text(&action[index]));
            match text(&action[0]) {
                "seed" => list(&action[1]).iter().for_each(|item| seed(&root, list(item))),
                "link" => fs::hard_link(path(1), path(2)).expect("link"),
                "exist" => {
                    let names = list(&action[1]).iter().filter(|name| root.join(text(name)).exists());
                    reads.push(names.cloned().collect());
                }
                "read" => reads.push(read(self.folder().encryption(), &path(1))),
                "keep" => self.media.keep(text(&action[1])),
                "open" => {
                    let file = self.media.file(text(&action[1])).expect("file");
                    open.insert(text(&action[1]).to_owned(), file.data(0..i64::MAX, true, false));
                }
                "release" => match open.remove(text(&action[1])) {
                    Some(request) => self.media.file(text(&action[1])).expect("file").cancel(request),
                    None => self.media.release(text(&action[1])),
                },
                "clean" => reads.push(json!(self.remove_stale(CUTOFF))),
                "remove" => {
                    let remove = |id: &str| _ = self.media.remove(id, action[2] == true);
                    reads.push(json!(removals(list(&action[1]).iter().map(text), remove)));
                }
                "track" => self.folder().track(text(&action[1])),
                "startup" => reads.push(json!(PurgeJournal::new(&root.join(PURGE_JOURNAL)).abandoned())),
                name => unsupported(&format!("purge files {name}")),
            }
        }
        reads
    }

    pub fn fetch(&mut self, actions: &[Value]) -> Vec<Value> {
        let mut session = Session {
            probe: self,
            channels: BTreeMap::new(),
            streams: Vec::new(),
            makes: Vec::new(),
            logs: BTreeMap::new(),
        };
        let mut reads = Vec::new();
        for action in actions {
            session.act(list(action), &mut reads);
        }
        let requests: Vec<_> = session.channels.into_keys().collect();
        for request in requests {
            self.media.file(FETCHED).expect("file").cancel(request);
            self.media.cancel_cached(request);
        }
        self.media.take_cached_events();
        self.media.take_events().expect("events");
        reads
    }
}

const FETCHED: &str = "probe-fetch";

struct Session<'a> {
    probe: &'a mut MediaProbe,
    channels: BTreeMap<RequestId, String>,
    streams: Vec<FetchId>,
    makes: Vec<MakeId>,
    logs: BTreeMap<String, Vec<Value>>,
}

impl Session<'_> {
    fn file(&mut self) -> &mut MediaFile {
        self.probe.media.file(FETCHED).expect("file")
    }

    fn log(&mut self, channel: &str, event: Value) {
        self.logs.entry(channel.to_owned()).or_default().push(event);
    }

    fn pump_cached(&mut self) {
        for event in self.probe.media.take_cached_events() {
            let (request, value) = match event {
                CachedEvent::Make(make, _) => {
                    self.makes.push(make);
                    continue;
                }
                CachedEvent::StopMaking(make) => {
                    let index = self.makes.iter().position(|known| *known == make);
                    self.log("previewDisposed", json!(index));
                    continue;
                }
                CachedEvent::Data(request, data) => (request, self.encode_data(&data)),
                CachedEvent::Done(request) => (request, json!("done")),
                CachedEvent::Failed(request) => (request, json!("failed")),
            };
            if let Some(channel) = self.channels.get(&request).cloned() {
                self.log(&channel, value);
            }
        }
    }

    fn encode_data(&self, data: &FileData) -> Value {
        let content = (data.size > 0).then(|| self.probe.read(data)).flatten().map(|bytes| hex(&bytes));
        json!([data.is_complete, data.size, content])
    }

    fn pump(&mut self) {
        self.pump_cached();
        for (_, event) in self.probe.media.take_events().expect("events") {
            let channel = |request: &RequestId| self.channels.get(request).cloned();
            match event {
                FileEvent::Fetch(fetch, ranges) => {
                    if !self.streams.contains(&fetch) {
                        self.streams.push(fetch);
                    }
                    let request = |(range, priority): &(std::ops::Range<i64>, FetchPriority)| {
                        json!([range.start, range.end, *priority as i64])
                    };
                    self.log("requests", ranges.iter().map(request).collect());
                }
                FileEvent::StopFetch(fetch) => {
                    let index = self.streams.iter().position(|stream| *stream == fetch);
                    self.log("disposed", json!(index));
                }
                FileEvent::Data(request, data) => {
                    let Some(channel) = channel(&request) else { continue };
                    let value = self.encode_data(&data);
                    self.log(&channel, value);
                    if data.is_complete {
                        self.log(&channel, json!("done"));
                    }
                }
                FileEvent::Status(_, status) => {
                    let status = if status == FileStatus::Local { json!("local") } else { encode(status) };
                    self.log("status", status);
                }
                FileEvent::Ranges(_, ranges) => self.log("ranges", pairs(&ranges)),
                FileEvent::Done(request) => {
                    let Some(channel) = channel(&request) else { continue };
                    if let Some(whole) = channel.strip_prefix("whole:") {
                        self.log(whole, json!("remote"));
                    }
                    self.log(channel.trim_start_matches("whole:"), json!("done"));
                }
                FileEvent::Failed(request) => {
                    let Some(channel) = channel(&request) else { continue };
                    self.log(channel.trim_start_matches("whole:"), json!("error"));
                }
                FileEvent::Stored(_) => {}
            }
        }
    }

    fn act(&mut self, action: &[Value], reads: &mut Vec<Value>) {
        let directory = self.probe.folder().path().with_file_name("fixture-transfer");
        let whole = 0..i64::MAX;
        let deliver = |session: &mut Self, stream: Option<usize>, result: &FetchResult| {
            let stream = stream.unwrap_or(session.streams.len() - 1);
            let fetch = session.streams[stream];
            session.file().receive(fetch, result);
        };
        let mut channel = None;
        match text(&action[0]) {
            "ranges" => channel = Some((self.file().ranges(), "ranges".to_owned())),
            "status" => channel = Some((self.file().status(action[1].as_i64()), "status".to_owned())),
            "full" if self.probe.folder().files(FETCHED).complete.exists() => {
                self.log(text(&action[1]), json!("local"));
                self.log(text(&action[1]), json!("done"));
            }
            "full" => {
                let request = self.probe.media.fetch(FETCHED, None, MediaReference::NONE, 0).expect("storage");
                channel = Some((request.expect("request"), format!("whole:{}", text(&action[1]))));
            }
            "range" => {
                let start = if action[5] == true { long(&action[2]) } else { 0 };
                let priorities = [FetchPriority::Default, FetchPriority::Elevated, FetchPriority::Maximum];
                let range = (start..long(&action[3]), priorities[long(&action[4]) as usize]);
                let request = self.probe.media.fetch(FETCHED, Some(range), MediaReference::NONE, 0).expect("storage");
                channel = Some((request.expect("request"), text(&action[1]).to_owned()));
            }
            "observe" => {
                let request = self.file().data(whole, action[2] == true, action[3] == true);
                channel = Some((request, text(&action[1]).to_owned()));
            }
            "cancel" => self.file().cancel_whole_fetches(),
            "stop" => {
                let name = text(&action[1]);
                let request = self.channels.iter().find(|(_, channel)| channel.trim_start_matches("whole:") == name);
                let request = *request.expect("a request").0;
                self.channels.remove(&request);
                self.file().cancel(request);
                self.probe.media.cancel_cached(request);
            }
            "fail" => {
                let fetch = *self.streams.last().expect("a fetch");
                self.file().fail(fetch);
            }
            "reset" => deliver(self, None, &FetchResult::Reset),
            "size" => deliver(self, None, &FetchResult::Size(long(&action[1]))),
            "progress" => deliver(self, None, &FetchResult::Progress(action[1].as_f64().expect("number") as f32)),
            "part" => {
                let data = bytes(&action[2]);
                let result = FetchResult::Part { offset: long(&action[1]), data: &data, is_last: action[3] == true };
                deliver(self, action.get(4).map(|index| long(index) as usize), &result);
            }
            "header" => deliver(self, None, &FetchResult::Header(&bytes(&action[1]))),
            "copy" => {
                let content = action[1].as_str().map(|_| bytes(&action[1]));
                let copy = |path: &Path| content.as_ref().is_some_and(|content| fs::write(path, content).is_ok());
                deliver(self, None, &FetchResult::CopyFile(&copy));
            }
            "move" => {
                let source = put(directory, &bytes(&action[1]));
                deliver(self, None, &FetchResult::MoveFile(&source));
                reads.push(json!(source.exists()));
            }
            "preview" => {
                let query = query("preview", action[3].as_str(), action[2] == true);
                let ticket = self.probe.folder().ticket(FETCHED).expect("ticket");
                channel = Some((self.probe.media.cached(&ticket, &query, true), text(&action[1]).to_owned()));
            }
            name @ ("previewFile" | "append" | "clear" | "finish") => {
                let content = action.get(1).map(bytes).unwrap_or_default();
                let source = (name == "previewFile").then(|| put(directory, &content));
                let part = match (name, &source) {
                    ("append", _) => CachedPart::Bytes(&content),
                    ("clear", _) => CachedPart::Reset,
                    (_, Some(source)) => CachedPart::File(source),
                    _ => CachedPart::End,
                };
                let make = *self.makes.last().expect("something to make");
                self.probe.media.receive_cached(make, part).expect("cached storage").expect("a part");
                reads.extend(source.map(|source| json!(source.exists())));
            }
            "counts" => reads.push(json!([self.streams.len(), self.makes.len()])),
            "events" => reads.push(json!(self.logs.remove(text(&action[1])).unwrap_or_default())),
            "read" => {
                let path = self.probe.folder().files(FETCHED).complete;
                reads.push(read(self.probe.folder().encryption(), &path));
            }
            name => unsupported(&format!("fetch {name}")),
        }
        self.channels.extend(channel);
        self.pump();
    }
}

pub fn holds(directory: &str, actions: &[Value]) -> Vec<Value> {
    let root = new_folder(Path::new(directory), "files-probe").join("media");
    let mut probe = MediaProbe::open(root.to_str().expect("text"), true, MediaEncryption::default());
    let (mut holds, mut reads) = (BTreeMap::new(), Vec::new());
    let id = |value: &Value| format!("test-{}", long(value));
    for action in actions {
        let action = list(action);
        match text(&action[0]) {
            "keep" => {
                probe.media.keep(&id(&action[1]));
                holds.insert(text(&action[2]), id(&action[1]));
            }
            "release" => {
                if let Some(id) = holds.remove(text(&action[1])) {
                    probe.media.release(&id);
                }
            }
            "suspend" => {
                let ids = BTreeSet::from([id(&action[1])]);
                probe.folder().suspend(&ids);
                probe.media.close(&ids);
            }
            "resume" => probe.folder().resume(&id(&action[1])),
            "write" => drop(probe.store(&id(&action[1]), &bytes(&action[2]))),
            "remove" => {
                let ids = action[2..].iter().map(id).filter(|id| probe.media.remove(id, action[1] == true));
                reads.push(ids.collect());
            }
            "read" => {
                let id = id(&action[1]);
                let content = fs::read(probe.folder().files(&id).complete).ok().map(|bytes| hex(&bytes));
                reads.push(json!([probe.folder().is_suspended(&id), content]));
            }
            name => unsupported(&format!("files media {name}")),
        }
    }
    reads
}

pub fn extra(directory: &str, op: &[Value]) -> Vec<Value> {
    let (root, data) = (format!("{directory}/extra-media"), bytes(&op[3]));
    let encryption = if op[2] == true { key(91, 31) } else { MediaEncryption::default() };
    let mut probe = MediaProbe::open(&root, false, encryption);
    let id = "fixture";
    let mut reads = Vec::new();
    match text(&op[1]) {
        "status" => {
            let first = probe.media.file(id).expect("file").status(Some(8));
            let (mut changes, mut closed) = (Vec::new(), 0);
            let mut collect = |probe: &mut MediaProbe| {
                for (_, event) in probe.media.take_events().expect("events") {
                    match event {
                        FileEvent::Status(request, status) if request == first => changes.push(encode(status)),
                        FileEvent::Failed(request) if request == first => closed += 1,
                        _ => {}
                    }
                }
            };
            collect(&mut probe);
            reads.push(encode(probe.status(id, Some(8))));
            reads.push(probe.open_ids());
            let ticket = probe.folder().ticket(id).expect("ticket");
            probe.media.store_range(&ticket, 0, &data).expect("a part");
            collect(&mut probe);
            reads.push(encode(probe.status(id, Some(8))));
            probe.purge_ids(&[id], false);
            collect(&mut probe);
            assert_eq!(closed, 1, "a purge ends the request");
            probe.folder().resume(id);
            changes.push(encode(probe.status(id, Some(8))));
            reads.push(json!(changes));
            probe.store(id, &data).expect("file");
            reads.extend([(); 2].map(|()| encode(probe.status(id, Some(8)))));
        }
        "preview" => return cached::preview(probe, id, &data),
        "other" => {
            let names = ["fixture", "fixture_partial", "other", "cache/extra"];
            for name in names {
                put(Path::new(&root).join(name), &data);
            }
            probe.media.keep(id);
            reads.extend(removals([].into_iter(), |_| {}));
            for _ in 0..2 {
                removals(names.into_iter(), |name| _ = probe.media.remove_other(name));
                let left = names.iter().filter(|name| Path::new(&root).join(name).exists());
                reads.push(left.collect::<Vec<_>>().into_iter().map(|name| json!(name)).collect());
                probe.media.release(id);
            }
        }
        name => unsupported(&format!("mediaextra {name}")),
    }
    reads
}

pub fn edge(directory: &str, op: &[Value]) -> Vec<Value> {
    if op[1] != "cache" {
        unsupported(&format!("mediaedge {}", op[1]));
    }
    let (root, data) = (format!("{directory}/mediaedge"), bytes(&op[3]));
    let encryption = if op[2] == true { key(38, 6) } else { MediaEncryption::default() };
    let mut probe = MediaProbe::open(&root, false, encryption);
    let source = put(Path::new(directory).join("source.bin"), &data);
    let mut reads = Vec::new();
    let contents = [
        ("tiny", CacheKind::ShortLived, CachedContent::Bytes(&data)),
        ("large", CacheKind::General, CachedContent::File(&source)),
    ];
    for (variant, kind, content) in contents {
        let path = probe.store_cached("edge", variant, kind, content).expect("cached file");
        let encryption = probe.folder().encryption();
        let is_encrypted = encryption.open(&path).is_ok_and(|reader| reader.is_encrypted());
        let name = path.to_str().and_then(|path| path.strip_prefix(&root)).expect("a path in the box");
        reads.push(json!([name, is_encrypted, read(encryption, &path)]));
    }
    reads.push(json!(source.exists()));
    reads
}

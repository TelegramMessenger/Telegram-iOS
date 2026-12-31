use std::collections::HashMap;
use std::fs::{self, File};
use std::io;
use std::ops::Range;
use std::sync::{Arc, Mutex};

use postbox_core::downloads::{
    Arrival, ArrivalSink, DownloadWatch, Loader, MediaPart, PartRequest, Priority, Status, Wanted,
};
use postbox_core::media_map::MediaMap;
use serde_json::{json, Value};

use crate::media_box::{is_present, Media};
use crate::media_contents::optional;
use crate::representations::{reader, temporary};
use crate::{bytes, list, long, text, unsupported};

#[derive(Clone, Default)]
pub struct Log(Arc<Mutex<HashMap<String, Vec<Value>>>>);

struct Stopped {
    log: Log,
    index: usize,
}

pub struct Session<'a> {
    pub media: &'a Media,
    id: String,
    pub log: Log,
    pub sinks: Arc<Mutex<Vec<ArrivalSink>>>,
    pub watches: HashMap<String, DownloadWatch>,
}

impl Log {
    pub fn add(&self, channel: &str, value: Value) {
        self.0.lock().expect("log").entry(channel.to_owned()).or_default().push(value);
    }

    pub fn has(&self, channel: &str) -> bool {
        self.0.lock().expect("log").contains_key(channel)
    }

    pub fn take(&self, channel: &str) -> Vec<Value> {
        self.0.lock().expect("log").remove(channel).unwrap_or_default()
    }
}

impl Drop for Stopped {
    fn drop(&mut self) {
        self.log.add("disposed", json!(self.index));
    }
}

pub fn pairs<'a>(ranges: impl IntoIterator<Item = &'a Range<i64>>) -> Value {
    ranges.into_iter().map(|range| json!([range.start, range.end])).collect()
}

fn status_row(status: Status) -> Value {
    let row = |progress: f32| if progress.fract() == 0.0 { json!(progress as i64) } else { json!(progress) };
    match status {
        Status::Remote(progress) => json!(["remote", row(progress)]),
        Status::Loading(progress) => json!(["fetching", true, row(progress)]),
        Status::Local => json!(["local"]),
    }
}

fn copy(data: Option<Vec<u8>>) -> Arrival {
    Arrival::Copy(Box::new(move |path| fs::write(path, data.ok_or(io::ErrorKind::NotFound)?)))
}

pub fn data(offset: i64, data: &[u8]) -> Arrival {
    Arrival::Data { offset, data: data.to_vec(), is_last: false }
}

impl<'a> Session<'a> {
    pub fn new(media: &'a Media, id: &str) -> Self {
        Self { media, id: id.to_owned(), log: Log::default(), sinks: Arc::default(), watches: HashMap::new() }
    }

    fn hold(&mut self, channel: &str, watch: Option<DownloadWatch>) -> bool {
        self.media.files.finish_writes();
        let is_held = watch.is_some();
        self.watches.extend(watch.map(|watch| (channel.to_owned(), watch)));
        is_held
    }

    pub fn stop(&mut self, channel: &str) {
        self.watches.remove(channel);
        self.media.files.finish_writes();
    }

    pub fn loader(&self) -> Loader {
        let (sinks, log) = (self.sinks.clone(), self.log.clone());
        Box::new(move |sink| {
            let mut sinks = sinks.lock().expect("sinks");
            let stopped = Stopped { log: log.clone(), index: sinks.len() };
            sinks.push(sink);
            log.add("events", json!("started"));
            Box::new(move |wanted: &[Wanted]| {
                let row = |wanted: &Wanted| json!([wanted.range.start, wanted.range.end, wanted.priority as u8]);
                stopped.log.add("requests", wanted.iter().map(row).collect());
            })
        })
    }

    pub fn started(&self) -> usize {
        self.sinks.lock().expect("sinks").len()
    }

    pub fn download(&mut self, channel: &str, range: Option<Range<i64>>, priority: Priority) -> bool {
        self.download_from(channel, range, priority, &["done"])
    }

    pub fn download_from(
        &mut self,
        channel: &str,
        range: Option<Range<i64>>,
        priority: Priority,
        stored: &'static [&'static str],
    ) -> bool {
        let (log, name) = (self.log.clone(), channel.to_owned());
        let finish = move |is_stored| {
            let events = if is_stored { stored } else { &["error"] };
            events.iter().for_each(|event| log.add(&name, json!(event)));
        };
        let watch = self.media.files.download(&self.id, range, priority, self.loader(), finish);
        self.hold(channel, watch)
    }

    pub fn send_to(&self, index: usize, arrival: Arrival) {
        let sink = self.sinks.lock().expect("sinks").get(index).cloned();
        if let Some(sink) = sink {
            sink.send(arrival);
        }
    }

    pub fn send(&self, arrival: Arrival) {
        self.send_to(self.started().wrapping_sub(1), arrival);
        self.media.files.finish_writes();
    }

    pub fn fetch(&mut self, range: Range<i64>, arrivals: Vec<Arrival>) -> &'static str {
        self.download("fetch", Some(range), Priority::Default);
        arrivals.into_iter().for_each(|arrival| self.send(arrival));
        self.stop("fetch");
        match self.log.take("fetch").last().and_then(Value::as_str) {
            Some("done") => "completed",
            Some(_) => "failed",
            None => "hung",
        }
    }

    pub fn watch_status(&mut self, size: Option<i64>) -> bool {
        let log = self.log.clone();
        let watch =
            self.media.files.observe_status(&self.id, size, move |status| log.add("status", status_row(status)));
        self.hold("status", watch)
    }

    pub fn watch_ranges(&mut self) -> bool {
        let log = self.log.clone();
        let watch = self.media.files.observe_ranges(&self.id, move |stored| {
            stored.iter().for_each(|stored| log.add("ranges", pairs(&stored.ranges)));
            if stored.is_none_or(|stored| stored.is_complete) {
                log.add("ranges", json!("done"));
            }
        });
        self.hold("ranges", watch)
    }

    pub fn watch_part(
        &mut self,
        channel: &str,
        request: PartRequest,
        describe: impl Fn(&MediaPart, Option<Vec<u8>>) -> Value + Send + 'static,
    ) -> bool {
        let (log, name) = (self.log.clone(), channel.to_owned());
        let encryption = self.media.files.encryption().clone();
        let watch = self.media.files.observe_part(&self.id, request, move |part| {
            if let Some(part) = &part {
                let content = reader(&encryption, &part.path);
                log.add(&name, describe(part, content.and_then(|reader| reader.read_part(part.offset, part.size))));
            }
            if part.is_none_or(|part| part.is_complete) {
                log.add(&name, json!("done"));
            }
        });
        self.hold(channel, watch)
    }

    pub fn part(&mut self, range: Range<i64>) -> (Option<Value>, bool) {
        let request = PartRequest { range: Some(range), ..PartRequest::default() };
        let describe = |part: &MediaPart, content| {
            json!([part.is_complete, part.offset, part.size, optional(content).as_str().unwrap_or_default()])
        };
        self.watch_part("part", request, describe);
        self.stop("part");
        let rows = self.log.take("part");
        let is_complete = rows.last().is_some_and(|row| row == "done");
        (rows.into_iter().find(Value::is_array), is_complete)
    }

    fn arrival(&self, action: &[Value]) -> Option<Arrival> {
        let content = |value: &Value| value.as_str().map(|_| bytes(value));
        Some(match text(&action[0]) {
            "push" => {
                let mut data = bytes(&action[2]);
                if let [_, _, _, _, start, end] = action {
                    data = data[long(start) as usize..long(end) as usize].to_vec();
                }
                Arrival::Data { offset: long(&action[1]), data, is_last: action[3] == true }
            }
            "header" => Arrival::Header(bytes(&action[1])),
            "size" => Arrival::Size(long(&action[1])),
            "progress" => Arrival::Progress(action[1].as_f64().expect("progress") as f32),
            "reset" => Arrival::Reset,
            "fail" => Arrival::Failed,
            "copy" => copy(content(&action[1])),
            "move" => {
                let path = format!("{}.source", self.media.path("moved"));
                content(&action[1]).inspect(|data| fs::write(&path, data).expect("file"));
                Arrival::Path(path)
            }
            "temp" => {
                let file = temporary(&self.media.path("temporary"), &content(&action[1]).unwrap_or_default());
                if action[1].is_null() {
                    fs::remove_file(file.path()).expect("file");
                }
                Arrival::Temporary(file)
            }
            _ => return None,
        })
    }

    pub fn store(&self, offset: i64, data: Vec<u8>) {
        let permit = self.media.files.permit(&self.id).expect("permit");
        self.media.files.store_part(permit, offset, data);
        self.media.files.finish_writes();
    }

    fn act(&mut self, action: &[Value], output: &mut Vec<Value>) {
        let channel = || text(&action[1]);
        match text(&action[0]) {
            "ranges" => drop(self.watch_ranges()),
            "status" => drop(self.watch_status(action[1].as_i64())),
            "full" => {
                let is_local = self.media.files.file(&self.id).is_complete;
                let stored = if is_local { &["local", "done"] } else { &["remote", "done"] };
                self.download_from(channel(), None, Priority::Default, stored);
            }
            "range" => {
                let start = if action[5] == true { long(&action[2]) } else { 0 };
                let priority = [Priority::Default, Priority::Elevated, Priority::Maximum][long(&action[4]) as usize];
                self.download(channel(), Some(start..long(&action[3])), priority);
            }
            "observe" => {
                let request = PartRequest {
                    is_incremental: action[2] == true,
                    waits_for_loading: action[3] == true,
                    ..PartRequest::default()
                };
                let describe = |part: &MediaPart, content: Option<Vec<u8>>| {
                    json!([part.is_complete, part.size, optional(content.filter(|_| part.size > 0))])
                };
                self.watch_part(channel(), request, describe);
            }
            "cancel" => {
                self.media.files.cancel_download(&self.id);
                self.media.files.finish_writes();
            }
            "stop" => self.stop(channel()),
            "part" => {
                let arrival =
                    Arrival::Data { offset: long(&action[1]), data: bytes(&action[2]), is_last: action[3] == true };
                self.send_to(action.get(4).map_or(self.started() - 1, |index| long(index) as usize), arrival);
                self.media.files.finish_writes();
            }
            "counts" => output.push(json!([self.started(), 0])),
            "events" => output.push(json!(self.events(channel()))),
            "read" => output.push(optional(self.media.contents.read(&self.media.path(&self.id)))),
            name => {
                let arrival = self.arrival(action).unwrap_or_else(|| unsupported(name));
                self.send(arrival);
                if name == "move" {
                    output.push(json!(is_present(&self.media.path("moved.source"))));
                }
            }
        }
    }

    fn events(&self, channel: &str) -> Vec<Value> {
        let name = |event: Value| if event == json!(["local"]) { json!("local") } else { event };
        self.log.take(channel).into_iter().map(name).collect()
    }

    fn check(&mut self, action: &[Value], output: &mut Vec<Value>) {
        let paths = self.media.files.paths(&self.id);
        let blocked =
            |rewrites: &Value| format!("{}{}", paths.partial, if rewrites == true { ".mbrotate" } else { "" });
        match text(&action[0]) {
            "begin" => {
                self.watches.remove("events");
                let range = (action.len() == 3).then(|| long(&action[1])..long(&action[2]));
                self.download("events", range, Priority::Default);
            }
            "late" => {
                self.check(&[json!("begin")], output);
                let old = self.started() - 2;
                self.send_to(old, Arrival::Data { offset: 0, data: vec![255], is_last: true });
                self.send_to(old, Arrival::Failed);
                self.media.files.finish_writes();
            }
            "events" => {
                let events = self.log.take("events");
                output.push(json!(events));
            }
            "ranges" => {
                self.watch_ranges();
                self.stop("ranges");
                output.push(self.log.take("ranges").swap_remove(0));
            }
            "status" => {
                let is_open = self.watch_status(None);
                self.stop("status");
                let names = self.log.take("status").into_iter().map(|mut row| row[0].take());
                output.push(names.chain((!is_open).then(|| json!("done"))).collect());
            }
            "data" => output.extend(self.part(long(&action[1])..long(&action[2])).0),
            "store" => self.store(long(&action[1]), bytes(&action[2])),
            "block" => fs::create_dir_all(blocked(&action[1])).expect("folder"),
            "repair" => fs::remove_dir(blocked(&action[1])).expect("folder"),
            "shorten" => {
                let file = File::options().write(true).open(&paths.partial).expect("file");
                file.set_len(long(&action[1]) as u64).expect("shorter file");
            }
            "meta" => {
                if let Some(content) = action.get(1) {
                    fs::write(paths.meta(), bytes(content)).expect("map");
                }
                let map = MediaMap::read(&paths.meta()).ok();
                output.push(json!(map.map(|map| json!([map.stored_size(), map.truncated_at(), pairs(map.ranges())]))));
            }
            "state" => {
                let [partial, complete] = [&paths.partial, &paths.complete];
                let present = [partial, &paths.meta(), complete].map(|path| is_present(path));
                let protected = [partial, complete].map(|path| self.media.contents.is_protected(path));
                output.push(present.into_iter().chain(protected).collect());
            }
            "read" => output.push(optional(self.media.contents.read(&paths.complete))),
            name => self.send(self.arrival(action).unwrap_or_else(|| unsupported(name))),
        }
    }
}

pub fn fetched(media: &Media, op: &[Value]) -> Vec<Value> {
    if op[1] == "reentry" {
        return many(media, &bytes(&op[2]));
    }
    let mut session = Session::new(media, "probe-fetch");
    let mut output = Vec::new();
    op[1..].iter().for_each(|action| session.act(list(action), &mut output));
    output
}

pub fn partial(directory: &str, op: &[Value]) -> Vec<Value> {
    let media = Media::open(directory, "partial-fixture", false);
    let mode = text(&op[1]);
    match mode {
        "plain" => {}
        "locked" => {
            media.set_key(None);
            media.files.encryption().set_key_provider(Some(Arc::new(|| None)));
            media.files.encryption().set_encrypts_writes(true);
        }
        _ => media.protect(11, if mode == "wrong" { 12 } else { 11 }, mode != "disabled"),
    }
    let mut session = Session::new(&media, "data");
    let mut output = Vec::new();
    op[2..].iter().for_each(|action| session.check(list(action), &mut output));
    output
}

pub fn many(media: &Media, content: &[u8]) -> Vec<Value> {
    let mut session = Session::new(media, "reentry");
    for index in 0..content.len() {
        session.download(&index.to_string(), Some(index as i64..index as i64 + 1), Priority::Default);
    }
    session.send(data(0, content));
    let is_done = |index: &usize| session.log.take(&index.to_string()) == ["done"];
    let done: Vec<_> = (0..content.len()).filter(is_done).collect();
    vec![json!(done), json!([]), json!(content.len() - done.len())]
}

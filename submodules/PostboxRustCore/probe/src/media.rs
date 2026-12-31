use std::fs::{self, OpenOptions};
use std::ops::Range;
use std::os::unix::fs::symlink;
use std::path::Path;
use std::sync::Arc;

use postbox_core::byte_ranges::ByteRanges;
use postbox_core::media_cipher::{FileCipher, Keystream, MediaEncryption, MediaKey, ReadFailure, HEADER_SIZE};
use postbox_core::media_file::{
    FetchId, FetchPriority, FetchResult, FileData, FileEvent, FilePaths, FileStatus, MediaFile, RequestId,
};
use postbox_core::media_file_map::FileMap;
use serde_json::{json, Value};

use crate::{bytes, hex, list, long, migration, text, unsupported};

pub fn payload(count: usize, seed: u32) -> Vec<u8> {
    let mut state = seed;
    let next = || {
        state = state.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
        (state >> 24) as u8
    };
    std::iter::repeat_with(next).take(count).collect()
}

fn base64(bytes: Option<Vec<u8>>) -> Value {
    const DIGITS: &[u8; 64] = b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    let encode = |chunk: &[u8]| {
        let word = (0..3).fold(0, |word, index| word << 8 | usize::from(*chunk.get(index).unwrap_or(&0)));
        let digit = |index: usize| match index <= chunk.len() {
            true => DIGITS[word >> (18 - 6 * index) & 63] as char,
            false => '=',
        };
        (0..4).map(digit).collect::<String>()
    };
    bytes.map_or(Value::Null, |bytes| json!(bytes.chunks(3).map(encode).collect::<String>()))
}

fn sealed(key: MediaKey) -> Arc<MediaEncryption> {
    Arc::new(MediaEncryption::new(move || Some(key.clone()), true))
}

fn without_key() -> MediaEncryption {
    MediaEncryption::new(|| None, true)
}

fn numbered_key(id: u32, seed: u8) -> MediaKey {
    MediaKey { id, key: std::array::from_fn(|index| (index as u8).wrapping_mul(7).wrapping_add(seed)) }
}

pub fn contents(path: &Path) -> Value {
    fs::read(path).map_or(Value::Null, |bytes| json!(hex(&bytes)))
}

fn read_all(encryption: &MediaEncryption, path: &Path) -> Option<Vec<u8>> {
    encryption.open(path).ok()?.read_all()
}

fn is_encrypted(encryption: &MediaEncryption, path: &Path) -> bool {
    encryption.open(path).is_ok_and(|reader| reader.is_encrypted())
}

fn size_of(path: &Path) -> Option<u64> {
    fs::metadata(path).ok().map(|metadata| metadata.len())
}

pub fn pairs(ranges: &ByteRanges) -> Value {
    ranges.as_slice().iter().map(|range| json!([range.start, range.end])).collect()
}

pub fn status_name(status: FileStatus) -> &'static str {
    match status {
        FileStatus::Local => "local",
        FileStatus::Remote { .. } => "remote",
        FileStatus::Fetching { .. } => "fetching",
    }
}

fn paths(directory: &str, complete: &str, partial: &str) -> FilePaths {
    let path = |name: &str| Path::new(directory).join(name);
    FilePaths { complete: path(complete), partial: path(partial), map: path(&format!("{partial}.meta")) }
}

struct Harness {
    paths: FilePaths,
    encryption: Arc<MediaEncryption>,
    file: MediaFile,
}

impl Harness {
    fn new(paths: FilePaths, encryption: Arc<MediaEncryption>) -> Self {
        Self { file: MediaFile::new(paths.clone(), encryption.clone()), paths, encryption }
    }

    fn fetch(&mut self, range: Range<i64>, results: &[FetchResult]) -> &'static str {
        let request = self.file.fetch(range, FetchPriority::Default);
        let mut events = self.file.take_events();
        let fetch = events.iter().find_map(|event| match event {
            FileEvent::Fetch(id, _) => Some(*id),
            _ => None,
        });
        if let Some(fetch) = fetch {
            results.iter().for_each(|result| self.file.receive(fetch, result));
        }
        events.extend(self.file.take_events());
        self.file.cancel(request);
        if events.contains(&FileEvent::Done(request)) {
            "completed"
        } else if events.contains(&FileEvent::Failed(request)) {
            "failed"
        } else {
            "hung"
        }
    }

    fn data(&mut self, range: Range<i64>) -> FileData {
        let request = self.file.data(range, false, false);
        let events = self.file.take_events();
        self.file.cancel(request);
        let data = events.into_iter().find_map(|event| match event {
            FileEvent::Data(_, data) => Some(data),
            _ => None,
        });
        data.expect("the current data")
    }

    fn read(&mut self, range: Range<i64>) -> (FileData, Option<Vec<u8>>) {
        let data = self.data(range);
        let reader = self.encryption.open(&data.path).ok();
        let bytes = reader.and_then(|reader| reader.read(data.offset as u64, data.size as u64));
        (data, bytes)
    }

    fn ranges(&mut self) -> Value {
        let request = self.file.ranges();
        let events = self.file.take_events();
        self.file.cancel(request);
        let ranges = events.iter().find_map(|event| match event {
            FileEvent::Ranges(_, ranges) => Some(pairs(ranges)),
            _ => None,
        });
        ranges.expect("the current ranges")
    }

    fn status(&mut self, finished: &str) -> Value {
        let request = self.file.status(None);
        let events = self.file.take_events();
        self.file.cancel(request);
        let name = |event: &FileEvent| match event {
            FileEvent::Status(_, status) => Some(json!(status_name(*status))),
            FileEvent::Done(_) => Some(json!(finished)),
            _ => None,
        };
        events.iter().filter_map(name).collect()
    }

    fn map(&self) -> Value {
        let map = FileMap::read(&self.paths.map);
        map.map_or(Value::Null, |map| json!([map.stored(), map.size(), pairs(map.ranges())]))
    }

    fn initial_value(&self) -> Option<String> {
        let path = [&self.paths.partial, &self.paths.complete].into_iter().find(|path| path.exists())?;
        fs::read(path).ok()?.get(16..32).map(hex)
    }
}

struct Session {
    harness: Harness,
    fetch: Option<FetchId>,
    request: Option<RequestId>,
    messages: Vec<&'static str>,
}

impl Session {
    fn receive_events(&mut self) {
        for event in self.harness.file.take_events() {
            match event {
                FileEvent::Fetch(id, _) if self.fetch != Some(id) => {
                    self.fetch = Some(id);
                    self.messages.push("started");
                }
                FileEvent::Done(id) if self.request == Some(id) => self.messages.push("done"),
                FileEvent::Failed(id) if self.request == Some(id) => self.messages.push("error"),
                _ => {}
            }
        }
    }

    fn begin(&mut self, range: Option<Range<i64>>) {
        let file = &mut self.harness.file;
        if let Some(request) = self.request.take() {
            file.cancel(request);
        }
        self.request = Some(match range {
            Some(range) => file.fetch(range, FetchPriority::Default),
            None => file.fetch_whole(),
        });
        self.receive_events();
    }

    fn receive(&mut self, result: &FetchResult) {
        if let Some(fetch) = self.fetch {
            self.harness.file.receive(fetch, result);
            self.receive_events();
        }
    }

    fn apply(&mut self, action: &[Value], output: &mut Vec<Value>) {
        let paths = self.harness.paths.clone();
        let beside = |path: &Path, suffix: &str| path.with_extension(suffix);
        let blocked = |rewrite: &Value| match rewrite.as_bool() {
            Some(true) => beside(&paths.partial, "mbrotate"),
            _ => paths.partial.clone(),
        };
        match text(&action[0]) {
            "begin" => self.begin((action.len() == 3).then(|| long(&action[1])..long(&action[2]))),
            "events" => output.push(json!(std::mem::take(&mut self.messages))),
            "ranges" => output.push(self.harness.ranges()),
            "data" => {
                let (data, bytes) = self.harness.read(long(&action[1])..long(&action[2]));
                output.push(json!([data.is_complete, data.offset, data.size, bytes.map(|bytes| hex(&bytes))]));
            }
            "status" => output.push(self.harness.status("done")),
            "store" => {
                self.harness.file.store(long(&action[1]), &bytes(&action[2]));
                self.receive_events();
            }
            "push" => {
                let data = bytes(&action[2]);
                let start = action.get(4).map_or(0, long);
                let end = action.get(5).map_or(data.len() as i64, long);
                self.receive(&FetchResult::Part {
                    offset: long(&action[1]) + if action.len() == 6 { 0 } else { start },
                    data: &data[start as usize..end as usize],
                    is_last: action[3] == true,
                });
            }
            "reset" => self.receive(&FetchResult::Reset),
            "size" => self.receive(&FetchResult::Size(long(&action[1]))),
            "header" => self.receive(&FetchResult::Header(&bytes(&action[1]))),
            "copy" => {
                let data = action[1].as_str().map(|_| bytes(&action[1]));
                let copy = |path: &Path| data.as_ref().is_some_and(|data| fs::write(path, data).is_ok());
                self.receive(&FetchResult::CopyFile(&copy));
            }
            "move" | "temp" => {
                let source = beside(&paths.complete, "source");
                if action[1].is_string() {
                    fs::write(&source, bytes(&action[1])).expect("source file");
                }
                self.receive(&FetchResult::MoveFile(&source));
            }
            "block" => fs::create_dir_all(blocked(&action[1])).expect("directory"),
            "repair" => fs::remove_dir_all(blocked(&action[1])).expect("directory"),
            "shorten" => {
                let file = OpenOptions::new().write(true).open(&paths.partial).expect("partial file");
                file.set_len(long(&action[1]) as u64).expect("a shorter file");
            }
            "meta" => {
                if let Some(data) = action.get(1) {
                    fs::write(&paths.map, bytes(data)).expect("map file");
                }
                output.push(self.harness.map());
            }
            "state" => {
                let is_encrypted = |path| is_encrypted(&self.harness.encryption, path);
                output.push(json!([
                    paths.partial.exists(),
                    paths.map.exists(),
                    paths.complete.exists(),
                    is_encrypted(&paths.partial),
                    is_encrypted(&paths.complete)
                ]));
            }
            "read" => {
                let bytes = read_all(&self.harness.encryption, &paths.complete);
                output.push(json!(bytes.map(|bytes| hex(&bytes))));
            }
            "late" => {
                let Some(old) = self.fetch else { return };
                self.begin(None);
                self.harness.file.receive(old, &FetchResult::Part { offset: 0, data: &[255], is_last: true });
                self.harness.file.fail(old);
                self.receive_events();
            }
            name => panic!("unknown partial action {name}"),
        }
    }
}

pub fn partial(directory: &str, op: &[Value]) -> Vec<Value> {
    let root = format!("{directory}/partial-fixture");
    fs::create_dir_all(&root).expect("directory");
    let mode = text(&op[1]);
    let value = if mode == "wrong" { 12 } else { 11 };
    let key = MediaKey { id: u32::from(value), key: [value; 32] };
    let encryption = match mode {
        "plain" => MediaEncryption::default(),
        "locked" => without_key(),
        _ => MediaEncryption::new(move || Some(key.clone()), mode != "disabled"),
    };
    let harness = Harness::new(paths(&root, "data", "incomplete"), Arc::new(encryption));
    let mut session = Session { harness, fetch: None, request: None, messages: Vec::new() };
    let mut output = Vec::new();
    for action in &op[2..] {
        session.apply(list(action), &mut output);
    }
    output
}

pub fn partial_next(directory: &str, op: &[Value]) -> Vec<Value> {
    if op[1] != "full-path" {
        unsupported("partialnext");
    }
    let is_linked = op[2] == true;
    let root = format!("{directory}/partial-next-{is_linked}");
    fs::create_dir_all(&root).expect("directory");
    let paths = paths(&root, "complete", "partial");
    if is_linked {
        symlink(&paths.map, &paths.complete).expect("link");
    }
    let mut harness = Harness::new(paths.clone(), Arc::default());
    let existed = paths.complete.exists();
    let request = harness.file.fetch_whole();
    let events = harness.file.take_events().into_iter().filter_map(|event| match event {
        FileEvent::Fetch(..) => Some("started"),
        FileEvent::Done(_) => Some("completed"),
        FileEvent::Failed(_) => Some("error"),
        _ => None,
    });
    let events: Vec<_> = events.collect();
    let exists = paths.complete.exists();
    harness.file.cancel(request);
    if is_linked {
        fs::remove_file(&paths.complete).expect("link");
    }
    vec![json!(existed), json!(events), json!(exists), json!(paths.map.exists()), harness.status("completed")]
}

pub fn observe(encryption: &MediaEncryption, path: &Path, ranges: Option<&Value>) -> Vec<Value> {
    let reader = match encryption.open(path) {
        Err(ReadFailure::Missing) => return vec![json!("missing")],
        Err(ReadFailure::Unavailable) => return vec![json!("unavailable")],
        Ok(reader) => reader,
    };
    let read = |range: &Value| hex(&reader.read_padded(long(&range[0]), long(&range[1]) as usize));
    let content = match ranges {
        Some(ranges) => list(ranges).iter().map(read).collect(),
        None => json!(reader.read_all().map(|bytes| hex(&bytes))),
    };
    let format = if reader.is_encrypted() { "encrypted" } else { "plain" };
    vec![json!(format), json!(reader.size()), json!(size_of(path)), content]
}

pub fn encryption(directory: &str, op: &[Value]) -> Vec<Value> {
    let action = text(&op[1]);
    if action == "migration" {
        return migration::steps(directory, op);
    }
    let root = format!("{directory}/encryption-probe/files");
    fs::create_dir_all(&root).expect("directory");
    let path = Path::new(&root).join(hex(text(&op[2]).as_bytes()));
    let key = MediaKey { id: 5, key: std::array::from_fn(|index| index as u8 * 3 + 1) };
    let encryption = match action {
        "locked" => Arc::new(without_key()),
        _ => sealed(key),
    };
    let write = |bytes: &[u8]| encryption.write_cipher().expect("key").write(&mut &*bytes, &path).is_ok();
    match action {
        "write" => vec![json!(write(&bytes(&op[3])))],
        "stream" => {
            let is_written = write(&payload(long(&op[3]) as usize, long(&op[4]) as u32));
            vec![json!(is_written), json!(path.with_extension("mbtmp").exists())]
        }
        "read" | "locked" => observe(&encryption, &path, op.get(3)),
        "export" => {
            let output = path.with_extension("export");
            let is_exported = encryption.export(&path, &output).is_ok();
            let exported = contents(&output);
            let _ = fs::remove_file(&output);
            vec![json!(is_exported), exported]
        }
        name => panic!("unknown encrypted file action {name}"),
    }
}

pub fn reentry(directory: &str, payload: &[u8]) -> Vec<Value> {
    let mut harness = Harness::new(paths(directory, "reentry", "reentry.part"), Arc::default());
    let count = payload.len() as i64;
    let mut pending: Vec<_> = (0..count).map(|at| harness.file.fetch(at..at + 1, FetchPriority::Default)).collect();
    let requests = pending.clone();
    let mut fetch = None;
    for event in harness.file.take_events() {
        if let FileEvent::Fetch(id, _) = event {
            fetch = Some(id);
        }
    }
    harness.file.receive(fetch.expect("a fetch"), &FetchResult::Part { offset: 0, data: payload, is_last: false });
    let (mut completed, mut failed) = (Vec::new(), Vec::new());
    for event in harness.file.take_events() {
        let position = |id| requests.iter().position(|request| *request == id);
        match event {
            FileEvent::Done(id) => {
                completed.push(position(id));
                pending.retain(|request| *request != id);
                harness.file.cancel(id);
            }
            FileEvent::Failed(id) => failed.push(position(id)),
            _ => {}
        }
    }
    completed.sort_unstable();
    vec![json!(completed), json!(failed), json!(pending.len())]
}

fn part(offset: i64, data: &[u8]) -> FetchResult<'_> {
    FetchResult::Part { offset, data, is_last: false }
}

fn moved(harness: &mut Harness, fill: u8, then: &[i64]) -> &'static str {
    let source = harness.paths.complete.with_extension("tmp");
    fs::write(&source, [fill; 20]).expect("source file");
    let sizes = then.iter().map(|size| FetchResult::Size(*size));
    let results: Vec<_> = std::iter::once(FetchResult::MoveFile(&source)).chain(sizes).collect();
    harness.fetch(0..20, &results)
}

fn keystreams() -> Vec<Value> {
    let half = |index: usize| if index < 8 { 0x11 } else { 0xff };
    let ivs = [std::array::from_fn(|index| index as u8 * 13), std::array::from_fn(half), [0xff; 16]];
    let data = payload(5000, 7);
    let observe = |iv: [u8; 16]| {
        let keystream = Keystream::new(std::array::from_fn(|index| index as u8), iv);
        let apply =
            |offset: usize, mut bytes: Vec<u8>| json!([keystream.apply(&mut bytes, offset as u64), hex(&bytes)]);
        let piece = |offset: usize, count: usize| apply(offset, data[offset..offset + count].to_vec());
        let samples = [(0, 5000), (1, 17), (15, 1), (16, 16), (31, 100), (4095, 905), (63, 1)];
        let samples: Value = samples.into_iter().map(|(offset, count)| piece(offset, count)).collect();
        let whole = piece(0, 5000);
        let mut position = 0;
        let pieces = [3, 13, 16, 1, 700, 4267].map(|count| {
            position += count;
            piece(position - count, count)
        });
        let decrypted = apply(1234, bytes(&whole[1])[1234..4321].to_vec());
        json!([samples, whole, pieces, decrypted])
    };
    ivs.map(observe).into()
}

fn header_layout() -> Vec<Value> {
    let cipher = |id, seed| FileCipher::new(&numbered_key(id, seed));
    let own = cipher(0x0102_0304, 1);
    let (header, _) = own.new_header();
    let (other, _) = own.new_header();
    let opens = |cipher: FileCipher| json!(cipher.keystream(&header).is_some());
    let damaged = [8, 12, 20, 40, 63].map(|index| {
        let mut damaged: [u8; HEADER_SIZE] = header;
        damaged[index] ^= 1;
        own.keystream(&damaged).is_some()
    });
    vec![
        json!(header.len()),
        json!(hex(&header[..8])),
        json!(header[8]),
        json!(header[9]),
        json!(header[10..12]),
        json!(header[12..16]),
        json!(own.keystream(&header).is_some()),
        json!([hex(&header[16..32]), hex(&other[16..32])]),
        opens(cipher(0x0102_0304, 2)),
        opens(cipher(7, 1)),
        json!(damaged),
    ]
}

fn rewrites(root: &str) -> Vec<Value> {
    let data = payload(4000, 1);
    let mut harness = Harness::new(paths(root, "resource", "resource_partial"), sealed(numbered_key(1, 1)));
    let partial = harness.paths.partial.clone();
    let stored = |partial: &Path| base64(fs::read(partial).ok().map(|bytes| bytes[64..1064].to_vec()));
    let mut outcomes = vec![harness.fetch(0..4000, &[FetchResult::Size(4000), part(0, &data[..1000])])];
    let mut ivs = vec![harness.initial_value()];
    let first = stored(&partial);
    outcomes.push(harness.fetch(0..4000, &[part(500, &data[500..1500])]));
    ivs.push(harness.initial_value());
    let appended = stored(&partial);
    outcomes.push(harness.fetch(0..4000, &[FetchResult::Header(&[0xab; 100])]));
    ivs.push(harness.initial_value());
    let rotated = harness.encryption.open(&partial).ok().map(|reader| reader.read_padded(0, 1500));
    let leaves_copy = partial.with_extension("mbrotate").exists();
    outcomes.push(harness.fetch(0..4000, &[part(1000, &[0x11; 100])]));
    ivs.push(harness.initial_value());
    outcomes.push(harness.fetch(0..4000, &[FetchResult::Reset, part(0, &data[..10])]));
    let size_after_reset = size_of(&partial);
    ivs.push(harness.initial_value());
    outcomes.push(harness.fetch(0..4000, &[FetchResult::Size(4000), part(10, &data[10..])]));
    let complete = read_all(&harness.encryption, &harness.paths.complete);
    vec![
        json!(outcomes),
        json!(ivs),
        json!([first, appended]),
        base64(rotated),
        json!(leaves_copy),
        json!(size_after_reset),
        base64(complete),
    ]
}

fn locked(root: &str) -> Vec<Value> {
    let data = payload(1000, 1);
    let paths = paths(root, "resource", "resource_partial");
    let start = [FetchResult::Size(1000), part(0, &data[..400])];
    let written = Harness::new(paths.clone(), sealed(numbered_key(1, 1))).fetch(0..1000, &start);
    let before = contents(&paths.partial);
    let refused = Harness::new(paths.clone(), Arc::new(without_key())).fetch(0..1000, &[part(400, &data[400..])]);
    vec![json!(written), json!(refused), before, contents(&paths.partial), json!(paths.complete.exists())]
}

fn out_of_order(root: &str) -> Vec<Value> {
    let data = payload(100_000, 1);
    let paths = paths(root, "resource", "resource_partial");
    let encryption = sealed(numbered_key(1, 1));
    let mut harness = Harness::new(paths.clone(), encryption.clone());
    let first = [
        FetchResult::Size(100_000),
        part(70_000, &data[70_000..]),
        part(50_001, &data[50_001..70_000]),
        part(50_000, &data[50_000..50_001]),
    ];
    let first = harness.fetch(50_000..100_000, &first);
    let header = fs::read(&paths.partial).ok().map(|bytes| hex(&bytes[..8]));
    let was_complete = paths.complete.exists();
    let (partial, partial_bytes) = harness.read(60_000..60_100);
    let around = paths.read_partial(&encryption, 69_990..70_010);
    let plain = encryption.open(&paths.partial).ok().filter(|reader| !reader.is_encrypted());
    let plain_size = plain.and_then(|_| paths.read_partial(&encryption, 69_990..70_010)).map(|bytes| bytes.len());
    let mut reopened = Harness::new(paths.clone(), encryption.clone());
    let is_kept = reopened.data(50_000..50_064).is_complete;
    let last = reopened.fetch(0..50_000, &[part(1, &data[1..50_000]), FetchResult::Header(&data[..1])]);
    let reader = encryption.open(&paths.complete).ok();
    vec![
        json!(first),
        json!(header),
        json!(was_complete),
        json!([partial.is_complete, base64(partial_bytes)]),
        base64(around),
        json!(plain_size),
        json!(is_kept),
        json!(last),
        json!(paths.complete.exists()),
        json!(reader.as_ref().is_some_and(|reader| reader.is_encrypted())),
        json!(reader.as_ref().map(|reader| reader.size())),
        base64(reader.and_then(|reader| reader.read_all())),
        json!(reopened.data(99_990..200_000).size),
        reopened.ranges(),
    ]
}

fn unverifiable(root: &str) -> Vec<Value> {
    let data = payload(1000, 1);
    let own = paths(root, "resource", "resource_partial");
    let other = paths(root, "other", "other_partial");
    let key = sealed(numbered_key(1, 1));
    let start = [FetchResult::Size(1000), part(0, &data[..400])];
    let rest = [part(400, &data[400..])];
    let legacy = Harness::new(own.clone(), Arc::default()).fetch(0..1000, &start);
    let legacy_bytes = contents(&own.partial);
    let resumed = Harness::new(own.clone(), key.clone()).fetch(400..1000, &rest);
    let plain = contents(&own.complete);
    let encrypted = Harness::new(other.clone(), key).fetch(0..1000, &start);
    let before = contents(&other.partial);
    let refused = Harness::new(other.clone(), sealed(numbered_key(1, 9))).fetch(0..1000, &rest);
    vec![
        json!(legacy),
        legacy_bytes,
        json!(resumed),
        plain,
        json!(encrypted),
        before,
        json!(refused),
        contents(&other.partial),
        json!(other.map.exists()),
        json!(other.complete.exists()),
    ]
}

fn discarded_maps(root: &str) -> Vec<Value> {
    let data = payload(2000, 1);
    let observe = |damage: &str| {
        let paths = paths(root, damage, &format!("{damage}_partial"));
        let encryption = sealed(numbered_key(1, 1));
        let mut first = Harness::new(paths.clone(), encryption.clone());
        let started = first.fetch(0..2000, &[FetchResult::Size(2000), part(0, &data[..1000])]);
        let first_iv = first.initial_value();
        match damage {
            "missing" => fs::remove_file(&paths.map),
            "corrupt" => fs::write(&paths.map, [0xff; 7]),
            _ => OpenOptions::new().write(true).open(&paths.partial).and_then(|file| file.set_len(564)),
        }
        .expect("a damaged file");
        let mut second = Harness::new(paths.clone(), encryption.clone());
        let is_complete = second.data(0..10).is_complete;
        let size = size_of(&paths.partial);
        let finished = second.fetch(0..2000, &[FetchResult::Size(2000), part(0, &data)]);
        let bytes = read_all(&encryption, &paths.complete);
        json!([is_complete, size, finished, started, first_iv, second.initial_value(), base64(bytes)])
    };
    ["missing", "corrupt", "stale"].map(observe).into()
}

pub fn scenario(directory: &str, name: &str) -> Vec<Value> {
    let root = format!("{directory}/p2a-{name}");
    fs::create_dir_all(&root).expect("directory");
    let mut harness = Harness::new(paths(&root, "resource", "resource_partial"), Arc::default());
    let files = harness.paths.clone();
    match name {
        "v2_moved_temp_file" => vec![json!(moved(&mut harness, 0x22, &[])), contents(&files.complete)],
        "v2_moved_range_status_local" => {
            let (ranges, status) = (harness.file.ranges(), harness.file.status(Some(20)));
            harness.file.take_events();
            let source = files.complete.with_extension("tmp");
            fs::write(&source, [0x33; 20]).expect("source file");
            harness.file.fetch(0..20, FetchPriority::Default);
            let mut last = (false, Value::Null, "none");
            let mut fetch = None;
            for _ in 0..2 {
                for event in harness.file.take_events() {
                    match event {
                        FileEvent::Fetch(id, _) => fetch = Some(id),
                        FileEvent::Ranges(id, observed) if id == ranges => last.1 = pairs(&observed),
                        FileEvent::Done(id) if id == ranges => last.0 = true,
                        FileEvent::Status(id, observed) if id == status => last.2 = status_name(observed),
                        _ => {}
                    }
                }
                if let Some(fetch) = fetch.take() {
                    harness.file.receive(fetch, &FetchResult::MoveFile(&source));
                }
            }
            vec![json!(last.0), last.1, json!(last.2)]
        }
        "v2_moved_trailing_size_no_meta" => {
            let outcome = moved(&mut harness, 0x55, &[20]);
            vec![json!(outcome), json!(files.complete.exists()), json!(files.map.exists())]
        }
        "v2_failed_move_error" => {
            let missing = Path::new(&root).join("does-not-exist.tmp");
            let outcome = harness.fetch(0..20, &[FetchResult::MoveFile(&missing)]);
            vec![json!(outcome), json!(files.complete.exists())]
        }
        "enc_keystream_ref" => keystreams(),
        "enc_header_layout" => header_layout(),
        "enc_partial_rewrite_no_reuse" => rewrites(&root),
        "enc_partial_kept_locked_nokey" => locked(&root),
        "enc_partial_out_of_order" => out_of_order(&root),
        "enc_legacy_plain_unverifiable_locked" => unverifiable(&root),
        "enc_discarded_map_fresh_iv" => discarded_maps(&root),
        _ => unsupported(name),
    }
}

pub fn encode(status: FileStatus) -> Value {
    let number = |progress: f32| if progress.fract() == 0.0 { json!(progress as i64) } else { json!(progress) };
    match status {
        FileStatus::Local => json!(["local"]),
        FileStatus::Remote { progress } => json!(["remote", number(progress)]),
        FileStatus::Fetching { progress } => json!(["fetching", true, number(progress)]),
    }
}

fn started(events: &[FileEvent]) -> FetchId {
    let fetch = events.iter().find_map(|event| match event {
        FileEvent::Fetch(id, _) => Some(*id),
        _ => None,
    });
    fetch.expect("a fetch")
}

fn deliveries(events: &[FileEvent], request: RequestId) -> Vec<FileData> {
    let data = events.iter().filter_map(|event| match event {
        FileEvent::Data(id, data) if *id == request => Some(data.clone()),
        _ => None,
    });
    data.collect()
}

fn sizes(deliveries: &[FileData]) -> Value {
    deliveries.iter().map(|data| data.size).collect()
}

fn failed_fetch(harness: &mut Harness, watches_early: bool) -> Vec<Value> {
    if watches_early {
        harness.file.status(Some(10));
    }
    let request = harness.file.fetch_whole();
    let mut events = harness.file.take_events();
    harness.file.fail(started(&events));
    events.extend(harness.file.take_events());
    let has_failed = events.contains(&FileEvent::Failed(request));
    if !watches_early {
        harness.file.status(Some(10));
        events = harness.file.take_events();
    }
    let statuses = events.iter().filter_map(|event| match event {
        FileEvent::Status(_, status) => Some(encode(*status)),
        _ => None,
    });
    let mut output = vec![json!(has_failed), json!("generic"), statuses.collect()];
    if !watches_early {
        output.remove(1);
    }
    output
}

fn many_requests(harness: &mut Harness) -> Vec<Value> {
    const COUNT: i64 = 3000;
    let first = harness.file.fetch(0..1, FetchPriority::Default);
    let fetch = started(&harness.file.take_events());
    harness.file.receive(fetch, &part(0, &[0]));
    assert!(harness.file.take_events().contains(&FileEvent::Done(first)), "the first range is stored");
    for start in 1..=COUNT {
        harness.file.fetch(start..start + 1, FetchPriority::Default);
    }
    let fetch = started(&harness.file.take_events());
    harness.file.receive(fetch, &part(1, &[0; COUNT as usize]));
    let done = harness.file.take_events().into_iter().filter(|event| matches!(event, FileEvent::Done(_)));
    vec![json!(done.count())]
}

pub fn file_scenario(directory: &str, name: &str) -> Vec<Value> {
    let root = format!("{directory}/p2mb-{name}");
    fs::create_dir_all(&root).expect("directory");
    let mut harness = Harness::new(paths(&root, "resource", "resource_partial"), Arc::default());
    let files = harness.paths.clone();
    match name {
        "v2_reopen_consistent" => {
            let mut map = FileMap::default();
            map.fill(0..40);
            let is_written = fs::write(&files.partial, [0x7a; 100]).and_then(|()| map.write(&files.map)).is_ok();
            vec![json!(is_written), harness.ranges()]
        }
        "v2_retry_status_live" => failed_fetch(&mut harness, true),
        "v2_retry_status_late" => failed_fetch(&mut harness, false),
        "filemap_overflow_count" => {
            let head = [0x7bac_1487_u32, 0, 1 << 27, 0, 0].map(u32::to_le_bytes).concat();
            let is_written = fs::write(&files.map, head).is_ok();
            vec![json!(is_written), json!(FileMap::read(&files.map).is_none().then_some("generic"))]
        }
        "inc_finite_range" => {
            let request = harness.file.data(4..12, false, false);
            harness.file.fetch_whole();
            let mut events = harness.file.take_events();
            let fetch = started(&events);
            harness.file.receive(fetch, &part(4, &[5, 6, 7, 8]));
            events.extend(harness.file.take_events());
            let first = sizes(&deliveries(&events, request));
            harness.file.receive(fetch, &part(8, &[9, 10, 11, 12]));
            events.extend(harness.file.take_events());
            let all = deliveries(&events, request);
            let last = all.last().expect("data");
            vec![first, sizes(&all), json!(last.offset), json!(last.is_complete)]
        }
        "inc_final_completes_both" => {
            let growing = harness.file.data(0..i64::MAX, true, false);
            let whole = harness.file.data(0..i64::MAX, false, false);
            harness.file.fetch_whole();
            let mut events = harness.file.take_events();
            let fetch = started(&events);
            harness.file.receive(fetch, &part(0, &[1, 2]));
            harness.file.receive(fetch, &FetchResult::Part { offset: 2, data: &[3, 4], is_last: true });
            events.extend(harness.file.take_events());
            let (growing, whole) = (deliveries(&events, growing), deliveries(&events, whole));
            let is_complete = |data: &[FileData]| json!(data.last().is_some_and(|data| data.is_complete));
            let size = json!(growing.last().map(|data| data.size));
            vec![size, is_complete(&growing), sizes(&whole), is_complete(&whole)]
        }
        "inc_wait_suppresses_empty" => {
            let request = harness.file.data(0..i64::MAX, true, true);
            let before = harness.file.take_events();
            harness.file.fetch_whole();
            let mut events = before.clone();
            events.extend(harness.file.take_events());
            harness.file.receive(started(&events), &part(0, &[1, 2, 3]));
            events.extend(harness.file.take_events());
            let observe = |events: &[FileEvent]| -> Value {
                let read = |data: &FileData| {
                    let bytes = fs::read(&data.path).unwrap_or_default();
                    let bytes = &bytes[data.offset as usize..(data.offset + data.size) as usize];
                    json!([data.offset, data.size, data.is_complete, hex(bytes)])
                };
                deliveries(events, request).iter().map(read).collect()
            };
            vec![observe(&before), observe(&events)]
        }
        "reentry_3000" => many_requests(&mut harness),
        _ => unsupported(name),
    }
}

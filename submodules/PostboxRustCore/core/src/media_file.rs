use std::collections::BTreeMap;
use std::fs::{self, File, OpenOptions};
use std::io;
use std::ops::Range;
use std::os::unix::fs::FileExt;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::SystemTime;

use crate::byte_ranges::ByteRanges;
use crate::media_cipher::{
    create_private, encrypt, with_suffix, FileCipher, FileFormat, Keystream, MediaEncryption, HEADER_SIZE,
};
use crate::media_file_map::FileMap;

const HEADER: u64 = HEADER_SIZE as u64;
const CHUNK: i64 = 1024 * 1024;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct RequestId(pub(crate) u64);

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct FetchId(u64);

pub(crate) fn next_id() -> u64 {
    static NEXT: AtomicU64 = AtomicU64::new(1);
    NEXT.fetch_add(1, Ordering::Relaxed)
}

pub(crate) fn mark_used(path: &Path) {
    if let Ok(file) = File::open(path) {
        let _ = file.set_modified(SystemTime::now());
    }
}

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, PartialOrd, Ord)]
pub enum FetchPriority {
    #[default]
    Default,
    Elevated,
    Maximum,
}

pub enum FetchResult<'a> {
    Part { offset: i64, data: &'a [u8], is_last: bool },
    Header(&'a [u8]),
    Size(i64),
    Progress(f32),
    Reset,
    MoveFile(&'a Path),
    CopyFile(&'a dyn Fn(&Path) -> bool),
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum FileStatus {
    Remote { progress: f32 },
    Fetching { progress: f32 },
    Local,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct FileData {
    pub path: PathBuf,
    pub offset: i64,
    pub size: i64,
    pub is_complete: bool,
}

#[derive(Debug, Clone, PartialEq)]
pub enum FileEvent {
    Fetch(FetchId, Vec<(Range<i64>, FetchPriority)>),
    StopFetch(FetchId),
    Data(RequestId, FileData),
    Status(RequestId, FileStatus),
    Ranges(RequestId, ByteRanges),
    Done(RequestId),
    Failed(RequestId),
    Stored(i64),
}

#[derive(Debug, Clone)]
pub struct FilePaths {
    pub complete: PathBuf,
    pub partial: PathBuf,
    pub map: PathBuf,
}

impl FilePaths {
    pub fn read_partial(&self, encryption: &MediaEncryption, range: Range<i64>) -> Option<Vec<u8>> {
        let map = FileMap::read(&self.map)?;
        let range = range.start..range.end.min(map.size().unwrap_or(i64::MAX)).max(range.start);
        let reader = encryption.open(&self.partial).ok().filter(|_| map.contains(&range))?;
        Some(reader.read_padded(range.start, (range.end - range.start) as usize))
    }
}

struct RangeRequest {
    range: Range<i64>,
    priority: FetchPriority,
    is_whole: bool,
}

struct DataRequest {
    range: Range<i64>,
    is_incremental: bool,
    waits_for_fetch: bool,
    reported: Option<FileData>,
}

struct StatusRequest {
    size: Option<i64>,
    reported: Option<FileStatus>,
}

struct Fetch {
    id: FetchId,
    ranges_at_start: ByteRanges,
}

enum Storage {
    Undecided,
    Plain,
    Encrypted(Keystream),
    Locked,
}

pub struct MediaFile {
    paths: FilePaths,
    encryption: Arc<MediaEncryption>,
    partial: Option<PartialFile>,
    events: Vec<FileEvent>,
}

struct PartialFile {
    paths: FilePaths,
    encryption: Arc<MediaEncryption>,
    storage: Storage,
    map: FileMap,
    is_complete: bool,
    fetches: BTreeMap<RequestId, RangeRequest>,
    data: BTreeMap<RequestId, DataRequest>,
    statuses: BTreeMap<RequestId, StatusRequest>,
    ranges: BTreeMap<RequestId, Option<ByteRanges>>,
    wanted: Vec<(Range<i64>, FetchPriority)>,
    fetch: Option<Fetch>,
    has_fetched: bool,
}

fn clamped(range: &Range<i64>, path: &Path, size: u64) -> FileData {
    let end = range.end.min(size as i64);
    let offset = range.start.min(end);
    FileData { path: path.to_owned(), offset, size: end - offset, is_complete: true }
}

impl MediaFile {
    pub fn new(paths: FilePaths, encryption: Arc<MediaEncryption>) -> Self {
        Self { paths, encryption, partial: None, events: Vec::new() }
    }

    pub fn take_events(&mut self) -> Vec<FileEvent> {
        std::mem::take(&mut self.events)
    }

    pub fn is_idle(&self) -> bool {
        self.events.is_empty() && self.partial.as_ref().is_none_or(PartialFile::is_idle)
    }

    pub fn close(&mut self) {
        let Some(mut partial) = self.partial.take() else { return };
        partial.stop_fetch(&mut self.events);
        let PartialFile { fetches, data, statuses, ranges, .. } = partial;
        let requests =
            fetches.into_keys().chain(data.into_keys()).chain(statuses.into_keys()).chain(ranges.into_keys());
        self.events.extend(requests.map(FileEvent::Failed));
    }

    fn partial(&mut self) -> (&mut PartialFile, &mut Vec<FileEvent>) {
        let create = || PartialFile::open(self.paths.clone(), self.encryption.clone());
        (self.partial.get_or_insert_with(create), &mut self.events)
    }

    pub fn data(&mut self, range: Range<i64>, is_incremental: bool, waits_for_fetch: bool) -> RequestId {
        let (id, range) = (RequestId(next_id()), range.start.max(0)..range.end.max(0));
        if let Some(size) = self.encryption.content_size(&self.paths.complete) {
            mark_used(&self.paths.complete);
            self.events.push(FileEvent::Data(id, clamped(&range, &self.paths.complete, size)));
            return id;
        }
        let (partial, events) = self.partial();
        let waits_for_fetch = waits_for_fetch && !partial.has_fetched;
        let mut request = DataRequest { range, is_incremental, waits_for_fetch, reported: None };
        if !partial.report_data(id, &mut request, events) {
            partial.data.insert(id, request);
        }
        id
    }

    pub fn fetch(&mut self, range: Range<i64>, priority: FetchPriority) -> RequestId {
        self.request(RangeRequest { range, priority, is_whole: false })
    }

    pub fn fetch_whole(&mut self) -> RequestId {
        self.request(RangeRequest { range: 0..i64::MAX, priority: FetchPriority::Default, is_whole: true })
    }

    fn request(&mut self, request: RangeRequest) -> RequestId {
        let id = RequestId(next_id());
        if self.paths.complete.exists() {
            self.events.push(FileEvent::Done(id));
            return id;
        }
        let (partial, events) = self.partial();
        if partial.has(&request.range) {
            events.push(FileEvent::Done(id));
            partial.link_if_full();
        } else {
            partial.fetches.insert(id, request);
        }
        partial.update(events);
        id
    }

    pub fn status(&mut self, size: Option<i64>) -> RequestId {
        let id = RequestId(next_id());
        if self.paths.complete.exists() {
            mark_used(&self.paths.complete);
            self.events.extend([FileEvent::Status(id, FileStatus::Local), FileEvent::Done(id)]);
            return id;
        }
        let (partial, events) = self.partial();
        let mut request = StatusRequest { size, reported: None };
        partial.report_status(id, &mut request, events);
        partial.statuses.insert(id, request);
        id
    }

    pub fn ranges(&mut self) -> RequestId {
        let id = RequestId(next_id());
        if let Some(size) = self.encryption.content_size(&self.paths.complete) {
            self.events.extend([FileEvent::Ranges(id, (0..size as i64).into()), FileEvent::Done(id)]);
            return id;
        }
        let (partial, events) = self.partial();
        let mut reported = None;
        if !partial.report_ranges(id, &mut reported, events) {
            partial.ranges.insert(id, reported);
        }
        id
    }

    pub fn cancel(&mut self, id: RequestId) {
        let Some(partial) = &mut self.partial else { return };
        partial.data.remove(&id);
        partial.statuses.remove(&id);
        partial.ranges.remove(&id);
        if partial.fetches.remove(&id).is_some() {
            partial.update(&mut self.events);
        }
    }

    pub fn cancel_whole_fetches(&mut self) {
        if let Some(partial) = &mut self.partial {
            partial.fetches.retain(|_, request| !request.is_whole);
            partial.update(&mut self.events);
        }
    }

    pub fn store(&mut self, offset: i64, data: &[u8]) {
        if !self.paths.complete.exists() {
            let (partial, events) = self.partial();
            partial.receive(&FetchResult::Part { offset, data, is_last: false }, false, events);
        }
    }

    pub fn receive(&mut self, fetch: FetchId, result: &FetchResult) {
        if let Some(partial) = self.partial.as_mut().filter(|partial| partial.is_current(fetch)) {
            partial.receive(result, true, &mut self.events);
        }
    }

    pub fn fail(&mut self, fetch: FetchId) {
        if let Some(partial) = self.partial.as_mut().filter(|partial| partial.is_current(fetch)) {
            partial.fail(&mut self.events);
        }
    }
}

impl PartialFile {
    fn open(paths: FilePaths, encryption: Arc<MediaEncryption>) -> Self {
        let size = fs::metadata(&paths.partial).map(|metadata| metadata.len()).ok();
        let mut storage = match File::open(&paths.partial) {
            _ if !encryption.is_configured() => Storage::Plain,
            _ if size.unwrap_or(0) == 0 => Storage::Undecided,
            Ok(file) => match encryption.format(&file) {
                FileFormat::Plain => Storage::Plain,
                FileFormat::Encrypted(keystream) => Storage::Encrypted(keystream),
                FileFormat::Unavailable => Storage::Locked,
            },
            Err(_) => Storage::Plain,
        };
        let header = if matches!(storage, Storage::Encrypted(_) | Storage::Locked) { HEADER } else { 0 };
        let available = size.unwrap_or(0).saturating_sub(header) as i64;
        let stored = size.and_then(|_| FileMap::read(&paths.map));
        let map = stored.filter(|map| map.ranges().end().is_none_or(|end| end <= available));
        if map.is_none() {
            let _ = fs::remove_file(&paths.map);
            let _ = FileMap::default().write(&paths.map);
            if size.is_some() && matches!(storage, Storage::Encrypted(_)) {
                let _ = empty(&paths.partial);
                storage = Storage::Undecided;
            }
        }
        Self {
            is_complete: paths.complete.exists(),
            paths,
            encryption,
            storage,
            map: map.unwrap_or_default(),
            fetches: BTreeMap::new(),
            data: BTreeMap::new(),
            statuses: BTreeMap::new(),
            ranges: BTreeMap::new(),
            wanted: Vec::new(),
            fetch: None,
            has_fetched: false,
        }
    }

    fn is_idle(&self) -> bool {
        self.fetch.is_none()
            && self.fetches.is_empty()
            && self.data.is_empty()
            && self.statuses.is_empty()
            && self.ranges.is_empty()
    }

    fn is_current(&self, id: FetchId) -> bool {
        self.fetch.as_ref().is_some_and(|fetch| fetch.id == id)
    }

    fn has(&self, range: &Range<i64>) -> bool {
        self.is_complete || self.map.contains(range)
    }

    fn update(&mut self, events: &mut Vec<FileEvent>) {
        let ready: Vec<_> =
            self.fetches.iter().filter(|(_, request)| self.has(&request.range)).map(|(id, _)| *id).collect();
        for id in ready {
            self.fetches.remove(&id);
            events.push(FileEvent::Done(id));
        }
        let mut by_priority: BTreeMap<FetchPriority, ByteRanges> = BTreeMap::new();
        for request in self.fetches.values() {
            by_priority.entry(request.priority).or_default().insert(request.range.clone());
        }
        let known = self.fetch.as_ref().map_or(self.map.ranges(), |fetch| &fetch.ranges_at_start);
        let missing = by_priority.iter().flat_map(|(priority, ranges)| {
            ranges.without(known).as_slice().iter().map(|range| (range.clone(), *priority)).collect::<Vec<_>>()
        });
        let wanted: Vec<_> = missing.collect();
        if wanted != self.wanted {
            self.wanted.clone_from(&wanted);
            if wanted.is_empty() {
                self.stop_fetch(events);
            } else {
                let fetch = self.fetch.get_or_insert_with(|| {
                    self.has_fetched = true;
                    Fetch { id: FetchId(next_id()), ranges_at_start: self.map.ranges().clone() }
                });
                events.push(FileEvent::Fetch(fetch.id, wanted));
            }
        }
        self.report(events);
    }

    fn stop_fetch(&mut self, events: &mut Vec<FileEvent>) {
        events.extend(self.fetch.take().map(|fetch| FileEvent::StopFetch(fetch.id)));
    }

    fn fail(&mut self, events: &mut Vec<FileEvent>) {
        self.stop_fetch(events);
        self.wanted.clear();
        events.extend(std::mem::take(&mut self.fetches).into_keys().map(FileEvent::Failed));
        self.report(events);
    }

    fn receive(&mut self, result: &FetchResult, is_fetched: bool, events: &mut Vec<FileEvent>) {
        if !self.is_complete && self.apply(result, events).is_err() && is_fetched {
            self.fail(events);
            return;
        }
        self.link_if_full();
        self.update(events);
    }

    fn apply(&mut self, result: &FetchResult, events: &mut Vec<FileEvent>) -> io::Result<()> {
        match *result {
            FetchResult::Part { offset, data, is_last } => {
                self.write(offset, data, events)?;
                if let Some(end) = self.map.ranges().end().filter(|_| is_last) {
                    self.set_size(end.max(offset + data.len() as i64));
                }
            }
            FetchResult::Header(data) => self.write(0, data, events)?,
            FetchResult::Size(size) => self.set_size(size),
            FetchResult::Progress(progress) => self.map.progress = Some(progress),
            FetchResult::Reset => {
                if !self.map.ranges().is_empty() {
                    self.map = FileMap::default();
                    self.save_map();
                }
                if matches!(self.storage, Storage::Encrypted(_)) {
                    let _ = empty(&self.paths.partial);
                    self.storage = Storage::Undecided;
                }
            }
            FetchResult::MoveFile(path) => {
                match self.encryption.write_cipher() {
                    Some(cipher) => {
                        cipher.write(&mut File::open(path)?, &self.paths.complete)?;
                        let _ = fs::remove_file(path);
                    }
                    None => fs::rename(path, &self.paths.complete)?,
                }
                self.finish(events)?;
            }
            FetchResult::CopyFile(copy) => {
                self.copy(copy)?;
                self.finish(events)?;
            }
        }
        Ok(())
    }

    fn copy(&self, copy: &dyn Fn(&Path) -> bool) -> io::Result<()> {
        let copied = |path: &Path| if copy(path) { Ok(()) } else { Err(io::Error::other("the item isn't copied")) };
        let Some(cipher) = self.encryption.write_cipher() else { return copied(&self.paths.complete) };
        let plain = with_suffix(&self.paths.complete, ".mbcopy");
        let _ = fs::remove_file(&plain);
        let result = copied(&plain).and_then(|()| cipher.write(&mut File::open(&plain)?, &self.paths.complete));
        let _ = fs::remove_file(&plain);
        result
    }

    fn finish(&mut self, events: &mut Vec<FileEvent>) -> io::Result<()> {
        let size = fs::metadata(&self.paths.complete)?.len();
        self.is_complete = true;
        events.push(FileEvent::Stored(size as i64));
        let _ = fs::remove_file(&self.paths.partial);
        let _ = fs::remove_file(&self.paths.map);
        Ok(())
    }

    fn save_map(&self) {
        let _ = self.map.write(&self.paths.map);
    }

    fn set_size(&mut self, size: i64) {
        if self.map.set_size(size) {
            self.save_map();
        }
    }

    fn link_if_full(&mut self) {
        if !self.is_complete && self.map.is_full() {
            self.is_complete = true;
            let _ = File::open(&self.paths.partial).and_then(|file| file.sync_all());
            let _ = fs::hard_link(&self.paths.partial, &self.paths.complete);
        }
    }

    fn write(&mut self, offset: i64, data: &[u8], events: &mut Vec<FileEvent>) -> io::Result<()> {
        if matches!(self.storage, Storage::Undecided) {
            self.storage = match self.encryption.write_cipher() {
                Some(cipher) => {
                    let (header, keystream) = cipher.new_header();
                    writer(&self.paths.partial)?.write_all_at(&header, 0)?;
                    Storage::Encrypted(keystream)
                }
                None => Storage::Plain,
            };
        }
        let range = offset..offset + data.len() as i64;
        match &self.storage {
            Storage::Locked => return Err(io::ErrorKind::PermissionDenied.into()),
            Storage::Encrypted(_) if data.is_empty() => return Ok(()),
            Storage::Encrypted(_) => self.write_encrypted(&range, data)?,
            _ => writer(&self.paths.partial)?.write_all_at(data, offset as u64)?,
        }
        self.map.fill(range);
        self.save_map();
        events.push(FileEvent::Stored(self.map.stored()));
        Ok(())
    }

    fn write_encrypted(&mut self, range: &Range<i64>, data: &[u8]) -> io::Result<()> {
        let part = |own: &Range<i64>| &data[(own.start - range.start) as usize..(own.end - range.start) as usize];
        let whole = ByteRanges::from(range.clone());
        let mut fresh = whole.without(self.map.ranges());
        let is_same = |own: &Range<i64>| self.read_encrypted(own).is_ok_and(|stored| stored == part(own));
        if !whole.without(&fresh).as_slice().iter().all(is_same) {
            let cipher = self.encryption.cipher().ok_or(io::ErrorKind::PermissionDenied)?;
            self.storage = Storage::Encrypted(self.rewrite(&cipher)?);
            fresh = whole;
        }
        let file = writer(&self.paths.partial)?;
        for own in fresh.as_slice() {
            let mut bytes = part(own).to_vec();
            encrypt(self.keystream()?, &mut bytes, own.start as u64)?;
            file.write_all_at(&bytes, HEADER + own.start as u64)?;
        }
        Ok(())
    }

    fn keystream(&self) -> io::Result<&Keystream> {
        match &self.storage {
            Storage::Encrypted(keystream) => Ok(keystream),
            _ => Err(io::ErrorKind::PermissionDenied.into()),
        }
    }

    fn read_encrypted(&self, range: &Range<i64>) -> io::Result<Vec<u8>> {
        let mut bytes = vec![0; (range.end - range.start) as usize];
        File::open(&self.paths.partial)?.read_exact_at(&mut bytes, HEADER + range.start as u64)?;
        encrypt(self.keystream()?, &mut bytes, range.start as u64)?;
        Ok(bytes)
    }

    fn rewrite(&self, cipher: &FileCipher) -> io::Result<Keystream> {
        let temporary = with_suffix(&self.paths.partial, ".mbrotate");
        let _ = fs::remove_file(&temporary);
        let result = self.rewrite_to(cipher, &temporary);
        let result = result.and_then(|keystream| fs::rename(&temporary, &self.paths.partial).map(|()| keystream));
        if result.is_err() {
            let _ = fs::remove_file(&temporary);
        }
        result
    }

    fn rewrite_to(&self, cipher: &FileCipher, path: &Path) -> io::Result<Keystream> {
        let file = create_private(path)?;
        let (header, keystream) = cipher.new_header();
        file.write_all_at(&header, 0)?;
        for range in self.map.ranges().as_slice() {
            let mut start = range.start;
            while start < range.end {
                let end = range.end.min(start + CHUNK);
                let mut bytes = self.read_encrypted(&(start..end))?;
                encrypt(&keystream, &mut bytes, start as u64)?;
                file.write_all_at(&bytes, HEADER + start as u64)?;
                start = end;
            }
        }
        file.sync_all()?;
        Ok(keystream)
    }

    fn report(&mut self, events: &mut Vec<FileEvent>) {
        let mut data = std::mem::take(&mut self.data);
        data.retain(|id, request| !self.report_data(*id, request, events));
        self.data = data;
        let mut statuses = std::mem::take(&mut self.statuses);
        statuses.iter_mut().for_each(|(id, request)| self.report_status(*id, request, events));
        self.statuses = statuses;
        let mut ranges = std::mem::take(&mut self.ranges);
        ranges.retain(|id, reported| !self.report_ranges(*id, reported, events));
        self.ranges = ranges;
    }

    fn report_data(&self, id: RequestId, request: &mut DataRequest, events: &mut Vec<FileEvent>) -> bool {
        let range = &request.range;
        let partial = |size: i64, is_complete: bool| {
            let path = self.paths.partial.clone();
            FileData { path, offset: range.start, size, is_complete }
        };
        let complete = &self.paths.complete;
        let whole = self.is_complete.then(|| self.encryption.content_size(complete)).flatten();
        let data = if let Some(size) = whole {
            clamped(range, complete, size)
        } else if self.map.contains(range) {
            partial(range.end - range.start, true)
        } else {
            let mut stored = self.map.ranges().as_slice().iter().filter(|_| request.is_incremental);
            let around = stored.find(|stored| stored.contains(&range.start));
            partial(around.map_or(0, |stored| stored.end.min(range.end) - range.start), false)
        };
        let is_complete = data.is_complete;
        request.waits_for_fetch &= !is_complete && !self.has_fetched;
        if !request.waits_for_fetch && request.reported.as_ref() != Some(&data) {
            request.reported = Some(data.clone());
            events.push(FileEvent::Data(id, data));
        }
        is_complete
    }

    fn report_status(&self, id: RequestId, request: &mut StatusRequest, events: &mut Vec<FileEvent>) {
        let progress = match self.map.size().or(request.size) {
            Some(size) => self.map.stored() as f32 / size as f32,
            None => self.map.progress.filter(|_| self.fetch.is_some()).unwrap_or(0.0),
        };
        let status = match self.fetch {
            _ if self.is_complete => FileStatus::Local,
            Some(_) => FileStatus::Fetching { progress },
            None => FileStatus::Remote { progress },
        };
        if request.reported != Some(status) {
            request.reported = Some(status);
            events.push(FileEvent::Status(id, status));
        }
    }

    fn report_ranges(&self, id: RequestId, reported: &mut Option<ByteRanges>, events: &mut Vec<FileEvent>) -> bool {
        let size = self.is_complete.then(|| self.encryption.content_size(&self.paths.complete)).flatten();
        let ranges = match size {
            Some(size) => (0..size as i64).into(),
            None => self.map.ranges().clone(),
        };
        if reported.as_ref() == Some(&ranges) {
            return false;
        }
        *reported = Some(ranges.clone());
        events.push(FileEvent::Ranges(id, ranges));
        let is_done = self.is_complete || self.map.is_full();
        events.extend(is_done.then_some(FileEvent::Done(id)));
        is_done
    }
}

fn writer(path: &Path) -> io::Result<File> {
    OpenOptions::new().write(true).create(true).truncate(false).open(path)
}

fn empty(path: &Path) -> io::Result<()> {
    writer(path)?.set_len(0)
}

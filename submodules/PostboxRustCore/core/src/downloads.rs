use std::collections::{BTreeMap, HashMap};
use std::fs;
use std::io;
use std::iter;
use std::mem;
use std::ops::Range;
use std::ptr;
use std::sync::{Arc, Weak};

use crate::media_access::MediaPermit;
use crate::media_box::{Active, MediaBox};
use crate::media_map::MediaMap;
use crate::partial_file::PartialFile;
use crate::temporary_files::TemporaryFile;

const WHOLE: Range<i64> = 0..i64::MAX;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub enum Priority {
    Default,
    Elevated,
    Maximum,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Wanted {
    pub range: Range<i64>,
    pub priority: Priority,
}

pub type FileCopy = Box<dyn FnOnce(&str) -> io::Result<()> + Send>;

pub enum Arrival {
    Data { offset: i64, data: Vec<u8>, is_last: bool },
    Header(Vec<u8>),
    Size(i64),
    Progress(f32),
    Reset,
    Path(String),
    Temporary(TemporaryFile),
    Copy(FileCopy),
    Failed,
}

#[derive(Debug, Clone, Copy, PartialEq)]
pub enum Status {
    Remote(f32),
    Loading(f32),
    Local,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MediaPart {
    pub path: String,
    pub offset: i64,
    pub size: i64,
    pub is_complete: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct StoredRanges {
    pub ranges: Vec<Range<i64>>,
    pub is_complete: bool,
}

#[derive(Default)]
pub struct PartRequest {
    pub range: Option<Range<i64>>,
    pub extension: Option<String>,
    pub is_incremental: bool,
    pub waits_for_loading: bool,
}

pub type Loading = Box<dyn FnMut(&[Wanted]) + Send>;
pub type Loader = Box<dyn FnOnce(ArrivalSink) -> Loading + Send>;
type Observer = Box<dyn FnMut(&MediaBox, &State) -> bool + Send>;

struct Request {
    token: Weak<()>,
    range: Option<Range<i64>>,
    priority: Priority,
    finish: Box<dyn FnOnce(bool) + Send>,
}

struct Transfer {
    token: Arc<()>,
    known: MediaMap,
    wanted: Vec<Wanted>,
    loading: Loading,
}

struct State {
    file: PartialFile,
    is_complete: bool,
    is_loading: bool,
    has_loaded: bool,
}

pub(crate) struct Download {
    id: String,
    state: State,
    is_stopped: bool,
    requests: Vec<Request>,
    observers: Vec<(Weak<()>, Observer)>,
    transfer: Option<Transfer>,
}

pub(crate) type Downloads = HashMap<String, Download>;

#[derive(Clone)]
pub struct ArrivalSink {
    media: Weak<MediaBox>,
    transfer: Weak<()>,
    id: String,
}

pub struct DownloadWatch {
    media: Weak<MediaBox>,
    token: Arc<()>,
    id: String,
}

fn when_changed<T: Clone + PartialEq + Send>(mut notify: impl FnMut(T) + Send) -> impl FnMut(T) + Send {
    let mut last = None;
    move |value| {
        if last.as_ref() != Some(&value) {
            last = Some(value.clone());
            notify(value);
        }
    }
}

impl Request {
    fn range(&self) -> &Range<i64> {
        self.range.as_ref().unwrap_or(&WHOLE)
    }
}

impl DownloadWatch {
    fn new(media: &Arc<MediaBox>, id: &str) -> Self {
        Self { media: Arc::downgrade(media), token: Arc::default(), id: id.to_owned() }
    }
}

impl State {
    fn new(file: PartialFile, is_complete: bool) -> Self {
        Self { file, is_complete, is_loading: false, has_loaded: false }
    }

    fn complete(media: &MediaBox, id: &str) -> Option<Self> {
        let paths = media.paths(id);
        fs::metadata(&paths.complete).ok()?;
        media.touch(&paths.complete);
        Some(Self::new(PartialFile::new(media.encryption().clone(), paths), true))
    }

    fn open(media: &MediaBox, id: &str) -> Self {
        Self::complete(media, id).unwrap_or_else(|| {
            let file = PartialFile::open(media.encryption().clone(), media.paths(id));
            let is_complete = file.complete().unwrap_or(false);
            Self::new(file, is_complete)
        })
    }

    fn has(&self, range: &Range<i64>) -> bool {
        self.is_complete || self.file.map.stored_part(range.clone()).is_some()
    }

    fn status(&self, size: Option<i64>) -> Status {
        let map = &self.file.map;
        let progress = match map.truncated_at().or(size) {
            Some(size) => map.stored_size() as f32 / size.max(1) as f32,
            None => map.progress().filter(|_| self.is_loading).unwrap_or(0.0),
        };
        match self {
            Self { is_complete: true, .. } => Status::Local,
            Self { is_loading: true, .. } => Status::Loading(progress),
            _ => Status::Remote(progress),
        }
    }

    fn complete_size(&self) -> Option<i64> {
        self.is_complete.then(|| self.file.complete_size()).flatten()
    }

    fn ranges(&self) -> StoredRanges {
        match self.complete_size() {
            Some(size) => StoredRanges { ranges: iter::once(0..size).collect(), is_complete: true },
            None => StoredRanges { ranges: self.file.map.ranges().to_vec(), is_complete: false },
        }
    }

    fn part(&self, range: &Range<i64>, is_incremental: bool) -> MediaPart {
        let PartialFile { map, paths, .. } = &self.file;
        let part = |path: &str, part: Range<i64>, is_complete| MediaPart {
            path: path.to_owned(),
            offset: part.start,
            size: part.end - part.start,
            is_complete,
        };
        if let Some(size) = self.complete_size() {
            return part(&paths.complete, range.start.min(size)..range.end.min(size), true);
        }
        if let Some(stored) = map.stored_part(range.clone()) {
            return part(&paths.partial, stored, true);
        }
        let first = map.stored(range.clone()).next().filter(|part| is_incremental && part.start == range.start);
        part(&paths.partial, first.unwrap_or(range.start..range.start), false)
    }

    fn take(&mut self, arrival: Arrival) -> io::Result<Option<i64>> {
        let file = &mut self.file;
        let old_size = file.map.stored_size();
        match arrival {
            Arrival::Data { offset, data, is_last } => {
                let end = offset.saturating_add(data.len() as i64);
                file.write(offset, data)?;
                if is_last {
                    file.set_size(file.map.ranges().last().map_or(end, |range| range.end.max(end)))?;
                }
            }
            Arrival::Header(data) => file.write(0, data)?,
            Arrival::Size(size) => file.set_size(size)?,
            Arrival::Progress(progress) => file.map.set_progress(progress),
            Arrival::Reset => file.reset()?,
            Arrival::Path(path) => return self.replace(&path),
            Arrival::Temporary(source) => return self.replace(source.path()),
            Arrival::Copy(copy) => {
                let path = format!("{}.mbcopy", file.paths.complete);
                let _ = fs::remove_file(&path);
                let copied = copy(&path).and_then(|()| self.replace(&path));
                let _ = fs::remove_file(path);
                return copied;
            }
            Arrival::Failed => return Err(io::Error::other("the download failed")),
        }
        self.is_complete = file.complete()?;
        Ok(Some(file.map.stored_size()).filter(|size| *size != old_size))
    }

    fn replace(&mut self, path: &str) -> io::Result<Option<i64>> {
        let size = self.file.replace(path)?;
        self.is_complete = true;
        Ok(i64::try_from(size).ok())
    }
}

impl Transfer {
    fn start(media: &Arc<MediaBox>, id: &str, known: MediaMap, loader: Loader) -> Self {
        let token = Arc::default();
        let sink = ArrivalSink { media: Arc::downgrade(media), transfer: Arc::downgrade(&token), id: id.to_owned() };
        Self { token, known, wanted: Vec::new(), loading: loader(sink) }
    }
}

impl Download {
    fn open(media: &MediaBox, id: &str) -> Self {
        let paths = media.paths(id);
        for path in [&paths.partial, &paths.meta()] {
            media.touch(path);
        }
        Self {
            id: id.to_owned(),
            state: State::open(media, id),
            is_stopped: false,
            requests: Vec::new(),
            observers: Vec::new(),
            transfer: None,
        }
    }

    pub(crate) fn stop(&mut self) {
        self.is_stopped = true;
        self.requests.clear();
        self.transfer = None;
    }

    pub(crate) fn is_open(&self) -> bool {
        !self.is_stopped
    }

    fn reload(&mut self, media: &MediaBox) {
        self.state = State { has_loaded: self.state.has_loaded, ..State::open(media, &self.id) };
    }

    pub(crate) fn reopen(&mut self, media: &MediaBox) {
        self.reload(media);
        self.tell(media);
    }

    fn is_idle(&self) -> bool {
        self.requests.is_empty() && self.observers.is_empty()
    }

    fn tell(&mut self, media: &MediaBox) {
        self.state.is_loading = self.transfer.is_some();
        self.state.has_loaded |= self.state.is_loading;
        let state = &self.state;
        self.observers.retain_mut(|(_, tell)| !tell(media, state));
    }

    fn wanted(&self, known: &MediaMap) -> Vec<Wanted> {
        let mut unions = BTreeMap::<Priority, MediaMap>::new();
        for request in &self.requests {
            unions.entry(request.priority).or_default().fill(request.range().clone());
        }
        let mut wanted = Vec::new();
        for (priority, union) in unions {
            let missing = union.ranges().iter().flat_map(|range| known.missing(range.clone()));
            wanted.extend(missing.map(|range| Wanted { range, priority }));
        }
        wanted
    }

    fn update(&mut self, media: &MediaBox) {
        let state = &self.state;
        let is_stored = |request: &mut Request| state.has(request.range());
        for request in self.requests.extract_if(.., is_stored) {
            (request.finish)(true);
        }
        if self.requests.is_empty() {
            self.transfer = None;
        } else if let Some(mut transfer) = self.transfer.take() {
            let wanted = self.wanted(&transfer.known);
            if transfer.wanted != wanted {
                (transfer.loading)(&wanted);
                transfer.wanted = wanted;
            }
            self.transfer = Some(transfer);
        }
        self.tell(media);
    }

    fn take(&mut self, media: &MediaBox, arrival: Arrival) -> bool {
        let is_reset = matches!(arrival, Arrival::Reset);
        let taken = if self.state.is_complete { Ok(None) } else { self.state.take(arrival) };
        if let Some(size) = taken.as_ref().ok().copied().flatten() {
            media.set_size(&self.id, size);
        }
        if let Some(transfer) = self.transfer.as_mut().filter(|_| is_reset) {
            transfer.known.reset();
        }
        taken.is_ok()
    }

    fn fail(&mut self, media: &MediaBox) {
        self.transfer = None;
        let PartialFile { paths, map, .. } = &self.state.file;
        if fs::metadata(&paths.complete).is_ok() || !self.state.file.backs(map) {
            self.reload(media);
        }
        self.state.is_complete = self.state.is_complete || self.state.file.complete().unwrap_or(false);
        for request in mem::take(&mut self.requests) {
            let is_stored = self.state.has(request.range());
            (request.finish)(is_stored);
        }
        self.tell(media);
    }
}

impl ArrivalSink {
    pub fn send(&self, arrival: Arrival) {
        let Some(media) = self.media.upgrade() else { return };
        let Self { transfer, id, .. } = self.clone();
        media.with_active(move |media, active| {
            let is_current = |current: &Transfer| ptr::eq(Arc::as_ptr(&current.token), transfer.as_ptr());
            active.change_download(&id, |download| {
                if !download.transfer.as_ref().is_some_and(is_current) {
                    return;
                }
                match download.take(media, arrival) {
                    true => download.update(media),
                    false => download.fail(media),
                }
            });
        });
    }
}

impl Drop for DownloadWatch {
    fn drop(&mut self) {
        let Some(media) = self.media.upgrade() else { return };
        let (id, token) = (self.id.clone(), Arc::downgrade(&self.token));
        media.with_active(move |media, active| {
            active.change_download(&id, |download| {
                download.requests.retain(|request| !request.token.ptr_eq(&token));
                download.observers.retain(|(observer, _)| !observer.ptr_eq(&token));
                download.update(media);
            });
        });
    }
}

impl Active {
    pub(crate) fn change_download(&mut self, id: &str, change: impl FnOnce(&mut Download)) {
        if let Some(download) = self.downloads.get_mut(id) {
            change(download);
            if download.is_idle() {
                self.downloads.remove(id);
            }
        }
    }
}

impl MediaBox {
    fn with_download(
        self: &Arc<Self>,
        permit: MediaPermit,
        work: impl FnOnce(&Arc<Self>, Option<&mut Download>) + Send + 'static,
    ) {
        self.with_active(move |media, active| {
            if !media.access.is_valid(&permit) {
                return work(media, None);
            }
            let id = permit.id();
            active.downloads.entry(id.to_owned()).or_insert_with(|| Download::open(media, id));
            active.change_download(id, |download| {
                let State { file, is_complete, .. } = &download.state;
                let is_outdated = file.complete_size().is_some() != *is_complete
                    || download.transfer.is_none() && !file.backs(&file.map);
                if mem::take(&mut download.is_stopped) || is_outdated {
                    download.reopen(media);
                }
                work(media, Some(download));
            });
        });
    }

    fn observe_download(
        self: &Arc<Self>,
        id: &str,
        mut notify: impl FnMut(&Self, Option<&State>) -> bool + Send + 'static,
    ) -> Option<DownloadWatch> {
        let Ok(permit) = self.permit(id) else {
            notify(self, None);
            return None;
        };
        if let Some(state) = State::complete(self, id) {
            notify(self, Some(&state));
            return None;
        }
        let watch = DownloadWatch::new(self, id);
        let token = Arc::downgrade(&watch.token);
        self.with_download(permit, move |media, download| {
            let is_finished = notify(media, download.as_ref().map(|download| &download.state));
            if let Some(download) = download.filter(|_| !is_finished) {
                download.observers.push((token, Box::new(move |media, state| notify(media, Some(state)))));
            }
        });
        Some(watch)
    }

    pub fn download(
        self: &Arc<Self>,
        id: &str,
        range: Option<Range<i64>>,
        priority: Priority,
        loader: Loader,
        finish: impl FnOnce(bool) + Send + 'static,
    ) -> Option<DownloadWatch> {
        let Ok(permit) = self.permit(id) else {
            finish(false);
            return None;
        };
        if fs::metadata(self.paths(id).complete).is_ok() {
            finish(true);
            return None;
        }
        let watch = DownloadWatch::new(self, id);
        let request = Request { token: Arc::downgrade(&watch.token), range, priority, finish: Box::new(finish) };
        self.with_download(permit, move |media, download| {
            let Some(download) = download else { return (request.finish)(false) };
            if download.transfer.is_none() && !download.state.has(request.range()) {
                let known = download.state.file.map.clone();
                let _ = download.state.file.save();
                download.transfer = Some(Transfer::start(media, &download.id, known, loader));
            }
            download.requests.push(request);
            download.update(media);
        });
        Some(watch)
    }

    pub fn cancel_download(self: &Arc<Self>, id: &str) {
        let id = id.to_owned();
        self.with_active(move |media, active| {
            active.change_download(&id, |download| {
                download.requests.retain(|request| request.range.is_some());
                download.update(media);
            });
        });
    }

    pub fn store_part(self: &Arc<Self>, permit: MediaPermit, offset: i64, data: Vec<u8>) {
        self.with_download(permit, move |media, download| {
            if let Some(download) = download {
                download.take(media, Arrival::Data { offset, data, is_last: false });
                download.update(media);
            }
        });
    }

    pub fn observe_status(
        self: &Arc<Self>,
        id: &str,
        size: Option<i64>,
        notify: impl FnMut(Status) + Send + 'static,
    ) -> Option<DownloadWatch> {
        let mut notify = when_changed(notify);
        let mut is_watching = false;
        self.observe_download(id, move |_, state| {
            state.is_none_or(|state| {
                notify(state.status(size));
                let is_first = !mem::replace(&mut is_watching, true);
                is_first && state.is_complete
            })
        })
    }

    pub fn observe_ranges(
        self: &Arc<Self>,
        id: &str,
        notify: impl FnMut(Option<StoredRanges>) + Send + 'static,
    ) -> Option<DownloadWatch> {
        let mut notify = when_changed(notify);
        self.observe_download(id, move |_, state| {
            let ranges = state.map(State::ranges);
            let is_finished = ranges.as_ref().is_none_or(|ranges| ranges.is_complete);
            notify(ranges);
            is_finished
        })
    }

    pub fn observe_part(
        self: &Arc<Self>,
        id: &str,
        request: PartRequest,
        notify: impl FnMut(Option<MediaPart>) + Send + 'static,
    ) -> Option<DownloadWatch> {
        let PartRequest { range, extension, is_incremental, waits_for_loading } = request;
        let (range, permit) = (range.unwrap_or(WHOLE), self.permit(id).ok());
        let mut notify = when_changed(notify);
        self.observe_download(id, move |media, state| {
            let Some((state, permit)) = state.zip(permit.as_ref()) else {
                notify(None);
                return true;
            };
            let part = state.part(&range, is_incremental);
            let is_complete = part.is_complete;
            if is_complete {
                let extension = extension.as_deref().filter(|_| state.is_complete);
                let path = media.link(permit, &part.path, extension).ok();
                notify(path.map(|path| MediaPart { path, ..part }));
            } else if state.has_loaded || !waits_for_loading {
                notify(Some(part));
            }
            is_complete
        })
    }
}

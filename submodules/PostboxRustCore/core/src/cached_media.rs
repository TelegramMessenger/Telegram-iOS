use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, OpenOptions};
use std::io;
use std::path::{Path, PathBuf};

use crate::media_access::AccessTicket;
use crate::media_content::AppendWriter;
use crate::media_file::{mark_used, next_id, FileData, RequestId};
use crate::media_folder::{CacheKind, CachedContent, MediaFolder};

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct MakeId(u64);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CachedKey {
    pub id: String,
    pub variant: Option<(String, CacheKind)>,
}

#[derive(Debug, Clone, Copy)]
pub struct CachedQuery<'a> {
    pub variant: Option<(&'a str, CacheKind)>,
    pub extension: Option<&'a str>,
    pub is_whole_only: bool,
}

#[derive(Debug, Clone, Copy)]
pub enum CachedPart<'a> {
    Reset,
    Bytes(&'a [u8]),
    End,
    File(&'a Path),
}

#[derive(Debug, Clone, PartialEq)]
pub enum CachedEvent {
    Make(MakeId, CachedKey),
    StopMaking(MakeId),
    Data(RequestId, FileData),
    Done(RequestId),
    Failed(RequestId),
}

struct Request {
    ticket: AccessTicket,
    extension: Option<String>,
    is_whole_only: bool,
}

struct Making {
    key: CachedKey,
    ticket: AccessTicket,
    partial: PathBuf,
    complete: PathBuf,
    is_started: bool,
    writer: Option<AppendWriter>,
    data: FileData,
    requests: BTreeMap<RequestId, Request>,
}

#[derive(Default)]
pub(crate) struct CachedMedia {
    making: BTreeMap<MakeId, Making>,
    events: Vec<CachedEvent>,
}

fn file_size(path: &Path) -> io::Result<i64> {
    Ok(fs::metadata(path)?.len() as i64)
}

impl Making {
    fn restart(&mut self) -> io::Result<()> {
        self.writer = None;
        OpenOptions::new().write(true).create(true).truncate(true).open(&self.partial)?;
        self.is_started = true;
        Ok(())
    }

    fn store(&mut self, folder: &MediaFolder, part: CachedPart) -> io::Result<i64> {
        match part {
            CachedPart::Reset => {
                self.restart()?;
                let _ = fs::remove_file(&self.complete);
                Ok(0)
            }
            CachedPart::Bytes(bytes) => {
                if !self.is_started {
                    self.restart()?;
                }
                let writer = match &mut self.writer {
                    Some(writer) => writer,
                    writer => writer.insert(AppendWriter::open(folder.encryption(), &self.partial)?),
                };
                writer.append(bytes)?;
                file_size(&self.partial)
            }
            CachedPart::End if !self.is_started => Err(io::ErrorKind::NotFound.into()),
            CachedPart::End => {
                fs::rename(&self.partial, &self.complete)?;
                file_size(&self.complete)
            }
            CachedPart::File(path) => {
                folder.write_cached(&self.complete, CachedContent::File(path))?;
                let _ = fs::remove_file(&self.partial);
                file_size(&self.complete)
            }
        }
    }
}

impl CachedMedia {
    pub(crate) fn take_events(&mut self) -> Vec<CachedEvent> {
        std::mem::take(&mut self.events)
    }

    pub(crate) fn is_making(&self, id: &str) -> bool {
        self.making.values().any(|making| making.key.id == id)
    }

    fn finish(&mut self, folder: &MediaFolder, id: RequestId, request: &Request, complete: &Path) {
        let path = match &request.extension {
            Some(extension) => folder.link_file(&request.ticket, complete, extension),
            None => Ok(complete.to_owned()),
        };
        match (path, folder.encryption().content_size(complete)) {
            (Ok(path), Some(size)) => {
                let data = FileData { path, offset: 0, size: size as i64, is_complete: true };
                self.events.extend([CachedEvent::Data(id, data), CachedEvent::Done(id)]);
            }
            _ => self.events.push(CachedEvent::Failed(id)),
        }
    }

    pub(crate) fn request(
        &mut self,
        folder: &MediaFolder,
        ticket: &AccessTicket,
        query: &CachedQuery,
        is_made_if_missing: bool,
    ) -> RequestId {
        let id = RequestId(next_id());
        if !folder.is_valid(ticket) {
            self.events.push(CachedEvent::Failed(id));
            return id;
        }
        let request = Request {
            ticket: ticket.clone(),
            extension: query.extension.map(str::to_owned),
            is_whole_only: query.is_whole_only,
        };
        let variant = query.variant.map(|(variant, kind)| (variant.to_owned(), kind));
        let key = CachedKey { id: ticket.id().to_owned(), variant };
        let (partial, complete) = match query.variant {
            Some((variant, kind)) => folder.cached_files(ticket.id(), variant, kind),
            None => {
                let files = folder.files(ticket.id());
                (files.partial, files.complete)
            }
        };
        if folder.encryption().content_size(&complete).is_some() {
            mark_used(&complete);
            self.finish(folder, id, &request, &complete);
            return id;
        }
        let nothing = FileData { path: partial.clone(), offset: 0, size: 0, is_complete: false };
        if !is_made_if_missing {
            self.events.extend([CachedEvent::Data(id, nothing), CachedEvent::Done(id)]);
            return id;
        }
        let known = self.making.iter().find(|(_, making)| making.key == key).map(|(make, _)| *make);
        let make = known.unwrap_or_else(|| {
            let make = MakeId(next_id());
            self.events.push(CachedEvent::Make(make, key.clone()));
            make
        });
        let making = self.making.entry(make).or_insert_with(|| Making {
            key,
            ticket: ticket.clone(),
            partial,
            complete,
            is_started: false,
            writer: None,
            data: nothing.clone(),
            requests: BTreeMap::new(),
        });
        let data = if request.is_whole_only { nothing } else { making.data.clone() };
        self.events.push(CachedEvent::Data(id, data));
        making.requests.insert(id, request);
        id
    }

    pub(crate) fn receive(
        &mut self,
        folder: &MediaFolder,
        make: MakeId,
        part: CachedPart,
    ) -> Option<(PathBuf, io::Result<i64>)> {
        let result = self.making.get_mut(&make).map(|making| {
            let paths = [making.partial.clone(), making.complete.clone()];
            let result = folder.write(&making.ticket.clone(), &[&paths[0], &paths[1]], || making.store(folder, part));
            let [_, complete] = paths;
            (complete, result)
        });
        if let CachedPart::File(path) = part {
            if !matches!(result, Some((_, Ok(_)))) {
                let _ = fs::remove_file(path);
            }
        }
        let (complete, result) = result?;
        if matches!(part, CachedPart::End | CachedPart::File(_)) {
            if result.is_err() {
                self.stop(make);
            } else if let Some(making) = self.making.remove(&make) {
                self.events.push(CachedEvent::StopMaking(make));
                for (id, request) in &making.requests {
                    self.finish(folder, *id, request, &complete);
                }
            }
        } else if let (Ok(_), Some(making)) = (&result, self.making.get_mut(&make)) {
            let size = folder.encryption().content_size(&making.partial).unwrap_or(0) as i64;
            making.data.size = size;
            let requests = making.requests.iter().filter(|(_, request)| !request.is_whole_only);
            self.events.extend(requests.map(|(id, _)| CachedEvent::Data(*id, making.data.clone())));
        }
        Some((complete, result))
    }

    pub(crate) fn stop(&mut self, make: MakeId) {
        if let Some(making) = self.making.remove(&make) {
            self.events.push(CachedEvent::StopMaking(make));
            self.events.extend(making.requests.into_keys().map(CachedEvent::Failed));
        }
    }

    pub(crate) fn cancel(&mut self, id: RequestId) {
        let make = self.making.iter_mut().find_map(|(make, making)| {
            making.requests.remove(&id)?;
            making.requests.is_empty().then_some(*make)
        });
        if let Some(make) = make {
            self.stop(make);
        }
    }

    pub(crate) fn close(&mut self, ids: &BTreeSet<String>) {
        let closed: Vec<_> =
            self.making.iter().filter(|(_, making)| ids.contains(&making.key.id)).map(|(make, _)| *make).collect();
        closed.into_iter().for_each(|make| self.stop(make));
    }
}

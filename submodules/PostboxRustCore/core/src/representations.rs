use std::collections::HashMap;
use std::fs::{self, OpenOptions};
use std::io;
use std::sync::{Arc, Weak};

use crate::media_access::{Generations, MediaPermit};
use crate::media_box::{Lifetime, MediaBox, MediaFile, MediaPaths, StoreError};
use crate::media_files::link_or_copy;
use crate::temporary_files::TemporaryFile;

#[derive(Debug, Clone, PartialEq, Eq, Hash)]
pub enum Place {
    Representation { id: String, name: String, lifetime: Lifetime },
    Whole { id: String },
}

pub struct Request {
    pub place: Place,
    pub extension: Option<String>,
    pub is_complete_only: bool,
}

pub enum Part {
    Reset,
    Data(Vec<u8>),
    Done,
    Path(String),
    Temporary(TemporaryFile),
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum Event {
    File(MediaFile),
    Finished,
}

pub type Making = Box<dyn Send>;
pub type Maker = Box<dyn FnOnce(PartSink) -> Making + Send>;

struct Observer {
    token: Arc<()>,
    permit: MediaPermit,
    extension: Option<String>,
    is_complete_only: bool,
    notify: Box<dyn FnMut(Event) + Send>,
}

pub(crate) struct Context {
    token: Arc<()>,
    current: MediaFile,
    observers: Vec<Observer>,
    making: Option<Making>,
}

pub(crate) type Contexts = HashMap<Place, Context>;

#[derive(Clone)]
pub struct PartSink {
    media: Weak<MediaBox>,
    context: Weak<()>,
    place: Place,
    permit: MediaPermit,
}

pub struct Watch {
    media: Weak<MediaBox>,
    observer: Weak<()>,
    place: Place,
}

pub(crate) fn cancel(contexts: &mut Contexts, ids: &Generations) {
    contexts.retain(|place, _| !ids.contains_key(place.id()));
}

fn is_same(token: &Arc<()>, other: &Weak<()>) -> bool {
    std::ptr::eq(Arc::as_ptr(token), other.as_ptr())
}

impl Place {
    pub fn id(&self) -> &str {
        match self {
            Self::Representation { id, .. } | Self::Whole { id } => id,
        }
    }
}

impl Part {
    fn discard(self) {
        if let Self::Path(path) = self {
            let _ = fs::remove_file(path);
        }
    }

    fn is_last(&self) -> bool {
        matches!(self, Self::Done | Self::Path(_) | Self::Temporary(_))
    }
}

impl Observer {
    fn update(&mut self, media: &MediaBox, file: &MediaFile) {
        if self.is_complete_only && !file.is_complete {
            return;
        }
        let extension = self.extension.as_deref().filter(|_| file.is_complete);
        if let Ok(path) = media.link(&self.permit, &file.path, extension) {
            (self.notify)(Event::File(MediaFile { path, ..file.clone() }));
        }
        if file.is_complete {
            (self.notify)(Event::Finished);
        }
    }
}

impl PartSink {
    pub fn send(&self, part: Part) {
        let Some(media) = self.media.upgrade() else { return part.discard() };
        let sink = self.clone();
        media.with_active(move |media, active| {
            let contexts = &mut active.previews;
            let context = contexts.get_mut(&sink.place).filter(|context| is_same(&context.token, &sink.context));
            let Some(context) = context else {
                if !media.access.is_valid(&sink.permit) {
                    part.discard();
                }
                return;
            };
            if media.take_part(context, &sink, part) {
                contexts.remove(&sink.place);
            }
        });
    }
}

impl Drop for Watch {
    fn drop(&mut self) {
        let Some(media) = self.media.upgrade() else { return };
        let (place, observer) = (self.place.clone(), self.observer.clone());
        media.with_active(move |_, active| {
            let contexts = &mut active.previews;
            let Some(context) = contexts.get_mut(&place) else { return };
            context.observers.retain(|current| !is_same(&current.token, &observer));
            if context.observers.is_empty() {
                contexts.remove(&place);
            }
        });
    }
}

impl MediaBox {
    pub fn place_paths(&self, place: &Place) -> MediaPaths {
        match place {
            Place::Representation { id, name, lifetime } => self.representation_paths(id, name, *lifetime),
            Place::Whole { id } => self.paths(id),
        }
    }

    pub fn representation(
        self: &Arc<Self>,
        request: Request,
        maker: Option<Maker>,
        mut notify: impl FnMut(Event) + Send + 'static,
    ) -> Option<Watch> {
        let Request { place, extension, is_complete_only } = request;
        let Ok(permit) = self.permit(place.id()) else {
            notify(Event::Finished);
            return None;
        };
        let mut observer =
            Observer { token: Arc::default(), permit, extension, is_complete_only, notify: Box::new(notify) };
        let MediaPaths { complete, partial } = self.place_paths(&place);
        if let Some(size) = self.encryption().content_size(&complete) {
            self.touch(&complete);
            observer.update(self, &MediaFile { path: complete, size, is_complete: true });
            return None;
        }
        let empty = MediaFile { path: partial, size: 0, is_complete: false };
        let Some(maker) = maker else {
            (observer.notify)(Event::File(empty));
            (observer.notify)(Event::Finished);
            return None;
        };
        if is_complete_only {
            (observer.notify)(Event::File(empty.clone()));
        }
        let watch =
            Watch { media: Arc::downgrade(self), observer: Arc::downgrade(&observer.token), place: place.clone() };
        self.with_active(move |media, active| media.observe(&mut active.previews, place, observer, empty, maker));
        Some(watch)
    }

    fn observe(
        self: &Arc<Self>,
        contexts: &mut Contexts,
        place: Place,
        mut observer: Observer,
        empty: MediaFile,
        maker: Maker,
    ) {
        if !self.access.is_valid(&observer.permit) {
            return (observer.notify)(Event::Finished);
        }
        let complete = self.place_paths(&place).complete;
        let size = self.encryption().content_size(&complete).filter(|_| !contexts.contains_key(&place));
        if let Some(size) = size {
            return observer.update(self, &MediaFile { path: complete, size, is_complete: true });
        }
        let create = || Context { token: Arc::default(), current: empty, observers: Vec::new(), making: None };
        let context = contexts.entry(place.clone()).or_insert_with(create);
        observer.update(self, &context.current);
        let permit = observer.permit.clone();
        context.observers.push(observer);
        if context.making.is_none() {
            let sink = PartSink { media: Arc::downgrade(self), context: Arc::downgrade(&context.token), place, permit };
            context.making = Some(maker(sink));
        }
    }

    fn take_part(&self, context: &mut Context, sink: &PartSink, part: Part) -> bool {
        let paths = self.place_paths(&sink.place);
        let is_done = part.is_last();
        let mut part = Some(part);
        let written = self.write(&sink.permit, &[&paths.partial, &paths.complete], || {
            part.take().map_or(Ok(()), |part| self.write_part(&paths, part))
        });
        if let Err(StoreError::Suspended) = written {
            part.into_iter().for_each(Part::discard);
            return false;
        }
        let size = |path: &str| self.encryption().content_size(path);
        context.current = match size(&paths.complete) {
            Some(size) => MediaFile { path: paths.complete, size, is_complete: is_done },
            None => MediaFile { size: size(&paths.partial).unwrap_or(0), path: paths.partial, is_complete: false },
        };
        for observer in &mut context.observers {
            if is_done && !context.current.is_complete {
                (observer.notify)(Event::Finished);
            } else {
                observer.update(self, &context.current);
            }
        }
        is_done
    }

    pub(crate) fn write_part(&self, paths: &MediaPaths, part: Part) -> io::Result<()> {
        let size = match part {
            Part::Reset => {
                OpenOptions::new().write(true).create(true).truncate(true).open(&paths.partial)?;
                let _ = fs::remove_file(&paths.complete);
                0
            }
            Part::Data(data) => {
                let mut appender = self.encryption().appender(&paths.partial).ok_or(io::ErrorKind::PermissionDenied)?;
                appender.append(data)?;
                fs::metadata(&paths.partial)?.len()
            }
            Part::Done => {
                let _ = link_or_copy(&paths.partial, &paths.complete);
                fs::metadata(&paths.complete)?.len()
            }
            Part::Path(path) => {
                let moved = self.encryption().move_in(&path, &paths.complete);
                let _ = fs::remove_file(path);
                moved.and_then(|()| fs::metadata(&paths.complete))?.len()
            }
            Part::Temporary(file) => {
                self.encryption().move_in(file.path(), &paths.complete)?;
                fs::metadata(&paths.complete)?.len()
            }
        };
        self.set_cached_size(&paths.complete, size);
        Ok(())
    }
}

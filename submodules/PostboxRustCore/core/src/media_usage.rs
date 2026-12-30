use std::collections::HashSet;
use std::fs::{self, DirEntry};
use std::str;
use std::sync::mpsc::channel;
use std::sync::{Arc, Weak};
use std::thread;
use std::time::Duration;

use postbox_sqlite::volume::run_in_background;

use crate::files::{original_name, FileInfo};
use crate::media_box::{remove_all, update, MediaBox};
use crate::media_files::is_scratch_name;
use crate::media_index::MediaIndex;

const BATCH: usize = 1000;
const PAUSE: Duration = Duration::from_millis(400);

enum StoredFile {
    Complete(FileInfo),
    Partial(FileInfo),
}

pub struct IndexUpdate {
    _holder: Arc<()>,
}

struct Reindexing {
    media: Weak<MediaBox>,
    holder: Weak<()>,
    pause: Duration,
}

fn stored_id(entry: &DirEntry) -> Option<String> {
    let is_file = entry.file_type().is_ok_and(|kind| kind.is_file());
    let mut name = original_name(entry.file_name()).filter(|_| is_file)?;
    if name.starts_with('.') || is_scratch_name(&name) {
        return None;
    }
    let id = name.strip_suffix("_partial.meta").or_else(|| name.strip_suffix("_partial"));
    name.truncate(id.unwrap_or(&name).len());
    Some(name)
}

impl StoredFile {
    fn info(&self) -> &FileInfo {
        let (Self::Complete(info) | Self::Partial(info)) = self;
        info
    }

    fn is_empty(&self) -> bool {
        !self.info().is_file || self.info().size == 0
    }

    fn space_used(&self) -> u64 {
        match self {
            _ if self.is_empty() => 0,
            Self::Complete(file) => file.size,
            Self::Partial(file) => file.allocated,
        }
    }
}

impl Reindexing {
    fn media(&self) -> Option<Arc<MediaBox>> {
        self.media.upgrade().filter(|_| self.holder.strong_count() > 0)
    }

    fn ask<T: Send + 'static>(
        media: &MediaBox,
        work: impl FnOnce(&mut MediaIndex) -> Option<T> + Send + 'static,
    ) -> Option<T> {
        let (sender, answer) = channel();
        update(media.index(), move |index| drop(sender.send(work(index))));
        answer.recv().ok().flatten()
    }

    fn add_unknown(&self, content_type: u8) -> Option<()> {
        let entries = fs::read_dir(&self.media()?.folder);
        let mut ids = entries.into_iter().flatten().flatten().filter_map(|entry| stored_id(&entry));
        loop {
            let media = self.media()?;
            let batch: HashSet<_> = ids.by_ref().take(BATCH).collect();
            if batch.is_empty() {
                return Some(());
            }
            let sizes = batch.into_iter().filter_map(|id| {
                let file = media.stored_file(&id).filter(|file| !file.is_empty())?;
                Some((id.into_bytes(), file.space_used() as i64))
            });
            let items: Vec<_> = sizes.collect();
            Self::ask(&media, move |index| index.add_unknown(&items, content_type).ok());
            drop(media);
            thread::sleep(self.pause);
        }
    }

    fn remove_missing(&self) -> Option<()> {
        let mut last = None;
        loop {
            let media = self.media()?;
            let Some((mut ids, next)) = Self::ask(&media, move |index| index.page(last, BATCH).ok()) else {
                return Some(());
            };
            let is_stored = |id: &str| media.stored_file(id).is_some_and(|file| !file.is_empty());
            ids.retain(|id| !str::from_utf8(id).is_ok_and(is_stored));
            remove_all(media.index(), ids);
            if next.is_none() {
                return Some(());
            }
            last = next;
            drop(media);
            thread::sleep(self.pause);
        }
    }
}

impl MediaBox {
    fn stored_file(&self, id: &str) -> Option<StoredFile> {
        let paths = self.paths(id);
        let complete = FileInfo::at(paths.complete).map(StoredFile::Complete);
        complete.or_else(|_| FileInfo::at(paths.partial).map(StoredFile::Partial)).ok()
    }

    pub fn space_used(&self, id: &str) -> u64 {
        self.stored_file(id).map_or(0, |file| file.space_used())
    }

    pub fn changed_at(&self, id: &str) -> Option<i64> {
        self.stored_file(id).map(|file| file.info().modified.0)
    }

    pub fn update_index(
        self: &Arc<Self>,
        unknown_type: u8,
        is_gentle: bool,
        done: impl FnOnce() + Send + 'static,
    ) -> IndexUpdate {
        let holder = Arc::new(());
        let pause = if is_gentle { PAUSE } else { Duration::ZERO };
        let reindexing = Reindexing { media: Arc::downgrade(self), holder: Arc::downgrade(&holder), pause };
        thread::spawn(move || {
            run_in_background();
            if reindexing.add_unknown(unknown_type).and_then(|()| reindexing.remove_missing()).is_some() {
                done();
            }
        });
        IndexUpdate { _holder: holder }
    }
}

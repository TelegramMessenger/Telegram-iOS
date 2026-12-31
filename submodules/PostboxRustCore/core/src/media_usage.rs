use std::collections::HashSet;
use std::fs::{self, DirEntry, Metadata};
use std::os::unix::fs::MetadataExt;
use std::str;
use std::sync::mpsc::channel;
use std::sync::{Arc, Weak};
use std::thread;
use std::time::Duration;

use postbox_sqlite::volume::run_in_background;

use crate::media_box::{remove_all, update, MediaBox};
use crate::media_files::is_scratch_name;
use crate::media_index::MediaIndex;

const BATCH: usize = 1000;
const PAUSE: Duration = Duration::from_millis(400);
const BLOCK_LENGTH: u64 = 512;

enum StoredFile {
    Complete(Metadata),
    Partial(Metadata),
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
    let mut name = entry.file_name().into_string().ok().filter(|_| is_file)?;
    if name.starts_with('.') || is_scratch_name(&name) {
        return None;
    }
    let id = name.strip_suffix("_partial.meta").or_else(|| name.strip_suffix("_partial"));
    name.truncate(id.unwrap_or(&name).len());
    Some(name)
}

impl StoredFile {
    fn metadata(&self) -> &Metadata {
        let (Self::Complete(metadata) | Self::Partial(metadata)) = self;
        metadata
    }

    fn is_empty(&self) -> bool {
        !self.metadata().is_file() || self.metadata().len() == 0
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
                Some((id.into_bytes(), file.metadata().len() as i64))
            });
            let items: Vec<_> = sizes.collect();
            Self::ask(&media, move |index| index.add_unknown(&items, content_type).ok())?;
            drop(media);
            thread::sleep(self.pause);
        }
    }

    fn remove_missing(&self) -> Option<()> {
        let mut last = None;
        loop {
            let media = self.media()?;
            let (mut ids, next) = Self::ask(&media, move |index| index.page(last, BATCH).ok())?;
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
        let complete = fs::symlink_metadata(paths.complete).map(StoredFile::Complete);
        complete.or_else(|_| fs::symlink_metadata(paths.partial).map(StoredFile::Partial)).ok()
    }

    pub fn space_used(&self, id: &str) -> u64 {
        match self.stored_file(id) {
            Some(file) if file.is_empty() => 0,
            Some(StoredFile::Complete(file)) => file.len(),
            Some(StoredFile::Partial(file)) => file.blocks() * BLOCK_LENGTH,
            None => 0,
        }
    }

    pub fn changed_at(&self, id: &str) -> Option<i64> {
        self.stored_file(id).map(|file| file.metadata().mtime())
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

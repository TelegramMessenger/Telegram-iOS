use std::fs::{self, File, OpenOptions};
use std::io::{self, ErrorKind, Write};
use std::ops::Range;
use std::sync::Arc;

use postbox_sqlite::volume::allow_holes;

use crate::files::{private, write_all_at};
use crate::media_box::MediaPaths;
use crate::media_cipher::{MediaCipher, HEADER_LENGTH};
use crate::media_files::{
    encrypted, link_or_copy, replace_file, stage_file, MediaEncryption, MediaReader, Opened, CHUNK,
};
use crate::media_map::MediaMap;

pub(crate) struct PartialFile {
    encryption: Arc<MediaEncryption>,
    pub(crate) paths: MediaPaths,
    pub(crate) map: MediaMap,
}

fn copy_parts(old: &MediaReader, new: &MediaReader, parts: impl Iterator<Item = Range<i64>>) -> io::Result<()> {
    allow_holes(&new.file);
    for part in parts {
        for start in part.clone().step_by(CHUNK) {
            let count = (part.end - start).min(CHUNK as i64);
            let mut chunk = old.read_part(start, count).filter(|chunk| chunk.len() as i64 == count);
            new.write(chunk.as_mut().ok_or(ErrorKind::UnexpectedEof)?, start)?;
        }
    }
    Ok(())
}

pub fn encrypt_partial_file(source: &str, meta: &str, destination: &str, cipher: &MediaCipher) -> io::Result<()> {
    let map = MediaMap::read(meta)?;
    let old = MediaReader::plain(File::open(source)?)?;
    let size = old.content_size();
    replace_file(destination, |file| {
        let new = MediaReader::encrypting(file.try_clone()?, cipher)?;
        let end = i64::try_from(size).map_err(|_| ErrorKind::InvalidData)?;
        copy_parts(&old, &new, map.ranges().iter().map(|range| range.start..range.end.min(end)))?;
        file.set_len(HEADER_LENGTH as u64 + size)?;
        file.sync_all()
    })
}

impl MediaReader {
    fn write(&self, data: &mut [u8], offset: i64) -> io::Result<()> {
        let position = u64::try_from(offset).map_err(|_| ErrorKind::InvalidInput)?;
        let Some(keystream) = &self.keystream else { return write_all_at(&self.file, data, position) };
        encrypted(keystream, data, position)?;
        write_all_at(&self.file, data, HEADER_LENGTH as u64 + position)
    }

    fn holds(&self, data: &[u8], offset: i64) -> bool {
        self.read_part(offset, data.len() as i64).is_some_and(|stored| stored == data)
    }
}

impl PartialFile {
    pub(crate) fn new(encryption: Arc<MediaEncryption>, paths: MediaPaths) -> Self {
        Self { encryption, paths, map: MediaMap::default() }
    }

    pub(crate) fn open(encryption: Arc<MediaEncryption>, paths: MediaPaths) -> Self {
        let mut file = Self::new(encryption, paths);
        match MediaMap::read(&file.paths.meta()).ok().filter(|map| file.backs(map)) {
            Some(map) => file.map = map,
            None if fs::metadata(&file.paths.partial).is_ok() => drop(file.create()),
            None => {}
        }
        file
    }

    pub(crate) fn backs(&self, map: &MediaMap) -> bool {
        let size = self.encryption.content_size(&self.paths.partial).unwrap_or(0);
        map.ranges().last().is_none_or(|last| last.end as u64 <= size)
    }

    fn create(&self) -> io::Result<File> {
        let _ = fs::remove_file(&self.paths.partial);
        let partial = &self.paths.partial;
        let file = private(&mut OpenOptions::new()).read(true).write(true).create_new(true).open(partial)?;
        allow_holes(&file);
        Ok(file)
    }

    fn reader(&self, file: File) -> io::Result<MediaReader> {
        match self.encryption.open_file(file) {
            Opened::Reader(reader) => Ok(reader),
            Opened::Missing | Opened::Unavailable => Err(ErrorKind::PermissionDenied.into()),
        }
    }

    fn file(&self) -> io::Result<MediaReader> {
        if !self.map.ranges().is_empty() {
            return self.reader(OpenOptions::new().read(true).write(true).open(&self.paths.partial)?);
        }
        let mut file = self.create()?;
        if let Some(cipher) = self.encryption.write_cipher() {
            file.write_all(&cipher.new_header().0)?;
        }
        self.reader(file)
    }

    pub(crate) fn save(&self) -> io::Result<()> {
        self.map.write(&self.paths.meta())
    }

    pub(crate) fn write(&mut self, offset: i64, mut data: Vec<u8>) -> io::Result<()> {
        let end = offset.checked_add(data.len() as i64).filter(|_| offset >= 0).ok_or(ErrorKind::InvalidInput)?;
        if data.is_empty() {
            return Ok(());
        }
        let file = self.file()?;
        let part = |range: &Range<i64>| (range.start - offset) as usize..(range.end - offset) as usize;
        if !file.is_encrypted() {
            file.write(&mut data, offset)?;
        } else if self.map.stored(offset..end).all(|range| file.holds(&data[part(&range)], range.start)) {
            for range in self.map.missing(offset..end) {
                file.write(&mut data[part(&range)], range.start)?;
            }
        } else {
            self.rewrite(&file, offset..end, &mut data)?;
        }
        self.map.fill(offset..end);
        self.save()
    }

    fn rewrite(&self, old: &MediaReader, range: Range<i64>, data: &mut [u8]) -> io::Result<()> {
        let cipher = self.encryption.cipher().ok_or(ErrorKind::PermissionDenied)?;
        let temporary = format!("{}.mbrotate", self.paths.partial);
        stage_file(temporary.as_ref(), self.paths.partial.as_ref(), |file| {
            let new = MediaReader::encrypting(file.try_clone()?, &cipher)?;
            let around =
                |kept: &Range<i64>| [kept.start..kept.end.min(range.start), kept.start.max(range.end)..kept.end];
            copy_parts(old, &new, self.map.ranges().iter().flat_map(around))?;
            new.write(data, range.start)?;
            file.sync_all()
        })
    }

    pub(crate) fn set_size(&mut self, size: i64) -> io::Result<()> {
        if self.map.truncated_at() == Some(size) {
            return Ok(());
        }
        self.map.truncate(size);
        self.save()
    }

    pub(crate) fn reset(&mut self) -> io::Result<()> {
        self.map.reset();
        self.save()?;
        self.create().map(drop)
    }

    pub(crate) fn complete(&self) -> io::Result<bool> {
        if self.map.truncated_at() != Some(self.map.stored_size()) {
            return Ok(false);
        }
        self.file()?.file.sync_all()?;
        match link_or_copy(&self.paths.partial, &self.paths.complete) {
            Err(error) if fs::metadata(&self.paths.complete).is_err() => Err(error),
            _ => Ok(true),
        }
    }

    pub(crate) fn replace(&mut self, path: &str) -> io::Result<u64> {
        self.encryption.move_in(path, &self.paths.complete)?;
        let size = fs::metadata(&self.paths.complete)?.len();
        self.map.reset();
        let _ = fs::remove_file(&self.paths.partial);
        let _ = fs::remove_file(self.paths.meta());
        Ok(size)
    }

    pub(crate) fn complete_size(&self) -> Option<i64> {
        self.encryption.content_size(&self.paths.complete).and_then(|size| i64::try_from(size).ok())
    }
}

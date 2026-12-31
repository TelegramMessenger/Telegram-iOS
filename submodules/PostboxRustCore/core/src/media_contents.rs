use std::fs::{self, OpenOptions};
use std::io::{self, ErrorKind, Read, Seek, SeekFrom, Write};
use std::path::Path;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError, Weak};

use postbox_sqlite::crypto::fill_random;

use crate::files::{normal_path, private, symlink, write_all_at};
use crate::media_cipher::HEADER_LENGTH;
use crate::media_files::{encrypt_file, encrypted, is_scratch_name, stage_file, MediaEncryption, MediaReader, Opened};

struct Folder {
    prefixes: Vec<String>,
    encryption: Weak<MediaEncryption>,
}

pub struct MediaContents {
    folders: Mutex<Vec<Folder>>,
    without_key: Arc<MediaEncryption>,
}

#[derive(Debug)]
pub enum CopyError {
    DestinationExists,
    SourceUnreadable,
    Failed(io::Error),
}

pub struct MediaCursor {
    reader: MediaReader,
    position: u64,
}

pub struct MediaAppender(MediaReader);

pub(crate) fn as_folder(path: &str) -> String {
    let path = normal_path(path);
    format!("{}/", path.strip_suffix('/').unwrap_or(&path))
}

pub(crate) fn random_name() -> io::Result<String> {
    let mut random = [0; 16];
    let is_random = fill_random(&mut random);
    is_random
        .then(|| format!("{:032x}", u128::from_ne_bytes(random)))
        .ok_or_else(|| io::Error::other("no random bytes"))
}

fn copy_tree(source: &Path, destination: &Path) -> io::Result<()> {
    let metadata = fs::symlink_metadata(source)?;
    if metadata.is_symlink() {
        return symlink(fs::read_link(source)?, destination);
    }
    if !metadata.is_dir() {
        return fs::copy(source, destination).map(drop);
    }
    fs::create_dir(destination)?;
    for entry in fs::read_dir(source)? {
        let entry = entry?;
        copy_tree(&entry.path(), &destination.join(entry.file_name()))?;
    }
    fs::set_permissions(destination, metadata.permissions())
}

impl Default for MediaContents {
    fn default() -> Self {
        let without_key = MediaEncryption::default();
        without_key.set_key_provider(Some(Arc::new(|| None)));
        Self { folders: Mutex::default(), without_key: Arc::new(without_key) }
    }
}

impl MediaContents {
    fn folders(&self) -> MutexGuard<'_, Vec<Folder>> {
        self.folders.lock().unwrap_or_else(PoisonError::into_inner)
    }

    pub fn protect(&self, folder: &str, encryption: &Arc<MediaEncryption>) {
        let mut prefixes = vec![as_folder(folder)];
        prefixes.extend(fs::canonicalize(folder).ok().and_then(|path| path.to_str().map(as_folder)));
        let mut folders = self.folders();
        folders.retain(|folder| folder.encryption.strong_count() > 0);
        folders.push(Folder { prefixes, encryption: Arc::downgrade(encryption) });
    }

    pub fn encryption(&self, path: &str) -> Arc<MediaEncryption> {
        let path = normal_path(path);
        let folders = self.folders();
        let matching = folders.iter().filter_map(|folder| {
            let lengths = folder.prefixes.iter().filter(|prefix| path.starts_with(*prefix)).map(String::len);
            Some((lengths.max()?, folder.encryption.upgrade()?))
        });
        let closest = matching.max_by_key(|(length, _)| *length);
        closest.map_or_else(|| self.without_key.clone(), |(_, encryption)| encryption)
    }

    pub fn open(&self, path: &str) -> Opened {
        self.encryption(path).open(path)
    }

    pub fn reader(&self, path: &str) -> Option<MediaReader> {
        match self.open(path) {
            Opened::Reader(reader) => Some(reader),
            Opened::Missing | Opened::Unavailable => None,
        }
    }

    pub fn cursor(&self, path: &str) -> Option<MediaCursor> {
        self.reader(path).map(|reader| MediaCursor { reader, position: 0 })
    }

    pub fn read(&self, path: &str) -> Option<Vec<u8>> {
        self.reader(path)?.read_all()
    }

    pub fn is_protected(&self, path: &str) -> bool {
        match self.open(path) {
            Opened::Missing => false,
            Opened::Unavailable => true,
            Opened::Reader(reader) => reader.is_encrypted(),
        }
    }

    pub fn write(&self, data: Vec<u8>, path: &str) -> io::Result<()> {
        self.encryption(path).write(data, path)
    }

    pub fn export(&self, path: &str, destination: &str) -> io::Result<()> {
        self.reader(path).ok_or(ErrorKind::NotFound)?.export(destination)
    }

    pub fn copy(&self, source: &str, destination: &str) -> Result<(), CopyError> {
        if fs::symlink_metadata(destination).is_ok() {
            return Err(CopyError::DestinationExists);
        }
        if Path::new(source).is_dir() {
            return copy_tree(source.as_ref(), destination.as_ref()).map_err(CopyError::Failed);
        }
        let reader = self.reader(source).ok_or(CopyError::SourceUnreadable)?;
        let copied = match reader.is_encrypted() {
            true => reader.export(destination),
            false => reader.copy_plain_file(destination),
        };
        copied.map_err(|error| match error.kind() {
            ErrorKind::AlreadyExists => CopyError::DestinationExists,
            _ => CopyError::Failed(error),
        })
    }

    pub fn encrypt_plain_files(&self, folder: &str) -> usize {
        let encryption = self.encryption(&as_folder(folder));
        let (Some(cipher), Ok(entries)) = (encryption.write_cipher(), fs::read_dir(folder)) else { return 0 };
        let encrypt = |entry: fs::DirEntry| {
            let (name, path) = (entry.file_name().into_string().ok()?, entry.path());
            let path = path.to_str().filter(|_| !name.starts_with('.') && !is_scratch_name(&name))?;
            let is_file = entry.file_type().is_ok_and(|kind| kind.is_file());
            let is_plain = is_file && matches!(encryption.open(path), Opened::Reader(reader) if !reader.is_encrypted());
            is_plain.then(|| encrypt_file(path, path, &cipher).ok()).flatten()
        };
        entries.flatten().filter_map(encrypt).count()
    }

    pub fn appender(&self, path: &str) -> Option<MediaAppender> {
        self.encryption(path).appender(path)
    }
}

impl MediaEncryption {
    pub fn appender(&self, path: &str) -> Option<MediaAppender> {
        let mut file =
            private(&mut OpenOptions::new()).read(true).write(true).create(true).truncate(false).open(path).ok()?;
        let cipher = self.write_cipher().filter(|_| file.metadata().is_ok_and(|metadata| metadata.len() == 0));
        if let Some(cipher) = cipher {
            if file.write_all(&cipher.new_header().0).is_err() {
                let _ = file.set_len(0);
                return None;
            }
        }
        match self.open_file(file) {
            Opened::Reader(reader) => Some(MediaAppender(reader)),
            Opened::Missing | Opened::Unavailable => None,
        }
    }
}

impl MediaReader {
    pub fn export(&self, destination: &str) -> io::Result<()> {
        let temporary = Path::new(destination).with_file_name(format!(".{}.tgexport", random_name()?));
        stage_file(&temporary, destination.as_ref(), |file| self.copy_content(file))
    }
}

impl MediaCursor {
    pub fn size(&self) -> u64 {
        self.reader.content_size()
    }

    pub fn position(&self) -> u64 {
        self.position
    }
}

impl Read for MediaCursor {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        let left = self.size().saturating_sub(self.position);
        let count = buffer.len().min(usize::try_from(left).unwrap_or(usize::MAX));
        let read = self.reader.read(&mut buffer[..count], self.position as i64)?;
        self.position += read as u64;
        Ok(read)
    }
}

impl Seek for MediaCursor {
    fn seek(&mut self, to: SeekFrom) -> io::Result<u64> {
        let position = match to {
            SeekFrom::Start(position) => Some(position),
            SeekFrom::Current(change) => self.position.checked_add_signed(change),
            SeekFrom::End(change) => self.size().checked_add_signed(change),
        };
        self.position = position.ok_or(ErrorKind::InvalidInput)?;
        Ok(self.position)
    }
}

impl MediaAppender {
    pub fn is_encrypted(&self) -> bool {
        self.0.is_encrypted()
    }

    pub fn append(&mut self, mut data: Vec<u8>) -> io::Result<u64> {
        let MediaReader { file, keystream, .. } = &mut self.0;
        let end = file.metadata()?.len();
        let start = if keystream.is_some() { HEADER_LENGTH as u64 } else { 0 };
        let offset = end.checked_sub(start).ok_or(ErrorKind::UnexpectedEof)?;
        if let Some(keystream) = keystream {
            encrypted(keystream, &mut data, offset)?;
        }
        let written = write_all_at(file, &data, end);
        if written.is_err() {
            let _ = file.set_len(end);
        }
        written.map(|()| offset)
    }
}

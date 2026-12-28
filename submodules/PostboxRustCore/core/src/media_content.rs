use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Seek, SeekFrom, Write};
use std::os::unix::fs::{FileExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Weak};

use postbox_sqlite::crypto::random_bytes;
use postbox_sqlite::system::clone_file;

use crate::media_cipher::{encrypt, FileFormat, Keystream, MediaEncryption, MediaReader, ReadFailure, HEADER_SIZE};

const SCRATCH_SUFFIXES: [&str; 3] = [".mbtmp", ".mbcopy", ".mbrotate"];

pub(crate) fn random_name() -> String {
    format!("{:032x}", u128::from_ne_bytes(random_bytes()))
}

pub fn is_scratch_name(name: &str) -> bool {
    SCRATCH_SUFFIXES.iter().any(|suffix| name.ends_with(suffix))
}

fn create_new(path: &Path) -> io::Result<File> {
    OpenOptions::new().write(true).create_new(true).mode(0o600).open(path)
}

pub(crate) fn replace_file(path: &Path, write: impl FnOnce(&mut File) -> io::Result<()>) -> io::Result<()> {
    let temporary = path.with_file_name(format!(".{}.tgexport", random_name()));
    let result =
        create_new(&temporary).and_then(|mut file| write(&mut file)).and_then(|()| fs::rename(&temporary, path));
    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

fn copy_folder(source: &Path, destination: &Path) -> io::Result<()> {
    fs::create_dir(destination)?;
    for entry in fs::read_dir(source)? {
        let entry = entry?;
        let (kind, source, destination) = (entry.file_type()?, entry.path(), destination.join(entry.file_name()));
        if kind.is_symlink() {
            std::os::unix::fs::symlink(fs::read_link(source)?, destination)?;
        } else if kind.is_dir() {
            copy_folder(&source, &destination)?;
        } else {
            fs::copy(source, destination)?;
        }
    }
    Ok(())
}

impl From<ReadFailure> for io::Error {
    fn from(failure: ReadFailure) -> Self {
        match failure {
            ReadFailure::Missing => io::ErrorKind::NotFound.into(),
            ReadFailure::Unavailable => io::Error::new(io::ErrorKind::PermissionDenied, "no key for this file"),
        }
    }
}

impl MediaEncryption {
    pub fn is_protected(&self, path: &Path) -> bool {
        File::open(path).is_ok_and(|file| !matches!(self.format(&file), FileFormat::Plain))
    }

    pub fn write(&self, mut bytes: &[u8], path: &Path) -> io::Result<()> {
        match self.write_cipher() {
            Some(cipher) => cipher.write(&mut bytes, path),
            None => replace_file(path, |file| file.write_all(bytes)),
        }
    }

    pub fn export(&self, source: &Path, destination: &Path) -> io::Result<()> {
        self.open(source)?.export(destination)
    }

    pub fn copy(&self, source: &Path, destination: &Path) -> io::Result<()> {
        if fs::symlink_metadata(destination).is_ok() {
            return Err(io::ErrorKind::AlreadyExists.into());
        }
        if source.is_dir() {
            return copy_folder(source, destination);
        }
        let reader = self.open(source)?;
        if reader.is_encrypted() {
            reader.export(destination)
        } else {
            reader.copy_plain(destination)
        }
    }

    pub fn encrypt_plain_files(&self, folder: &Path) -> usize {
        let Some(cipher) = self.write_cipher() else { return 0 };
        let mut count = 0;
        for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
            let name = entry.file_name();
            let name = name.to_string_lossy();
            let is_candidate = !name.starts_with('.')
                && !is_scratch_name(&name)
                && entry.file_type().is_ok_and(|kind| kind.is_file())
                && !self.is_protected(&entry.path());
            let encrypt = || cipher.write(&mut File::open(entry.path())?, &entry.path());
            if is_candidate && encrypt().is_ok() {
                count += 1;
            }
        }
        count
    }
}

impl MediaReader {
    pub fn export(&self, destination: &Path) -> io::Result<()> {
        replace_file(destination, |file| self.copy_to(file))
    }

    pub fn copy_plain(&self, destination: &Path) -> io::Result<()> {
        if self.is_encrypted() {
            return Err(io::ErrorKind::InvalidInput.into());
        }
        match clone_file(self.file(), destination) {
            Err(error) if error.kind() != io::ErrorKind::AlreadyExists => {}
            result => return result,
        }
        let mut file = create_new(destination)?;
        self.copy_to(&mut file).inspect_err(|_| {
            let _ = fs::remove_file(destination);
        })
    }
}

pub struct MediaCursor {
    reader: MediaReader,
    position: u64,
}

impl MediaCursor {
    pub fn new(reader: MediaReader) -> Self {
        Self { reader, position: 0 }
    }
}

impl Read for MediaCursor {
    fn read(&mut self, bytes: &mut [u8]) -> io::Result<usize> {
        let count = self.reader.read_at(bytes, self.position)?;
        self.position += count as u64;
        Ok(count)
    }
}

impl Seek for MediaCursor {
    fn seek(&mut self, target: SeekFrom) -> io::Result<u64> {
        let position = match target {
            SeekFrom::Start(position) => Some(position),
            SeekFrom::Current(offset) => self.position.checked_add_signed(offset),
            SeekFrom::End(offset) => self.reader.size().checked_add_signed(offset),
        };
        self.position = position.ok_or(io::ErrorKind::InvalidInput)?;
        Ok(self.position)
    }
}

pub struct AppendWriter {
    file: File,
    keystream: Option<Keystream>,
}

impl AppendWriter {
    pub fn open(encryption: &MediaEncryption, path: &Path) -> io::Result<Self> {
        let mut file = OpenOptions::new().read(true).write(true).create(true).truncate(false).mode(0o600).open(path)?;
        if file.metadata()?.len() == 0 {
            let Some(cipher) = encryption.write_cipher() else { return Ok(Self { file, keystream: None }) };
            let (header, keystream) = cipher.new_header();
            file.write_all(&header).inspect_err(|_| _ = file.set_len(0))?;
            return Ok(Self { file, keystream: Some(keystream) });
        }
        match encryption.format(&file) {
            FileFormat::Plain => Ok(Self { file, keystream: None }),
            FileFormat::Encrypted(keystream) => Ok(Self { file, keystream: Some(keystream) }),
            FileFormat::Unavailable => Err(ReadFailure::Unavailable.into()),
        }
    }

    pub fn is_encrypted(&self) -> bool {
        self.keystream.is_some()
    }

    pub fn append(&mut self, bytes: &[u8]) -> io::Result<u64> {
        let end = self.file.metadata()?.len();
        let header = if self.is_encrypted() { HEADER_SIZE as u64 } else { 0 };
        let offset = end.checked_sub(header).ok_or(io::ErrorKind::UnexpectedEof)?;
        let mut bytes = bytes.to_vec();
        if let Some(keystream) = &self.keystream {
            encrypt(keystream, &mut bytes, offset)?;
        }
        self.file.write_all_at(&bytes, end).inspect_err(|_| _ = self.file.set_len(end))?;
        Ok(offset)
    }
}

pub struct ProtectedFolders {
    folders: Vec<(PathBuf, Weak<MediaEncryption>)>,
    without_key: Arc<MediaEncryption>,
}

impl Default for ProtectedFolders {
    fn default() -> Self {
        Self { folders: Vec::new(), without_key: Arc::new(MediaEncryption::new(|| None, false)) }
    }
}

impl ProtectedFolders {
    pub fn add(&mut self, folder: &Path, encryption: &Arc<MediaEncryption>) {
        self.folders.retain(|(_, encryption)| encryption.strong_count() > 0);
        self.folders.push((folder.to_owned(), Arc::downgrade(encryption)));
        if let Some(real) = folder.canonicalize().ok().filter(|real| real != folder) {
            self.folders.push((real, Arc::downgrade(encryption)));
        }
    }

    pub fn encryption(&self, path: &Path) -> Arc<MediaEncryption> {
        let living = self.folders.iter().filter_map(|(folder, encryption)| Some((folder, encryption.upgrade()?)));
        let around = living.filter(|(folder, _)| path.starts_with(folder));
        let closest = around.max_by_key(|(folder, _)| folder.as_os_str().len());
        closest.map_or_else(|| self.without_key.clone(), |(_, encryption)| encryption)
    }
}

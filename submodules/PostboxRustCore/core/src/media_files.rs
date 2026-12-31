use std::fs::{self, File, OpenOptions};
use std::io::{self, ErrorKind, Seek, Write};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use postbox_sqlite::volume::clone_file;

use crate::files::{private, read_at, ALREADY_EXISTS, INVALID_ARGUMENT};
use crate::media_cipher::{has_signature, Keystream, Marker, MediaCipher, HEADER_LENGTH};
use crate::media_contents::random_name;
use crate::metadata::MediaEncryptionKey;

pub const CONFIGURED_MARKER_NAME: &str = ".encryption-configured";
pub const MIGRATED_MARKER_NAME: &str = ".encryption-migrated";
const SCRATCH_SUFFIXES: [&str; 3] = [".mbtmp", ".mbcopy", ".mbrotate"];
pub(crate) const CHUNK: usize = 1 << 20;

pub type KeyProvider = Arc<dyn Fn() -> Option<MediaEncryptionKey> + Send + Sync>;

#[derive(Default)]
struct State {
    key_provider: Option<KeyProvider>,
    generation: u64,
    cipher: Option<Arc<MediaCipher>>,
    encrypts_writes: bool,
    is_configured: bool,
}

#[derive(Default)]
pub struct MediaEncryption {
    state: Mutex<State>,
    configured_marker: Option<PathBuf>,
}

pub enum Opened {
    Missing,
    Unavailable,
    Reader(MediaReader),
}

pub struct MediaReader {
    pub(crate) file: File,
    content_size: u64,
    pub(crate) keystream: Option<Keystream>,
}

pub(crate) fn read_full(file: &File, buffer: &mut [u8], offset: u64) -> io::Result<usize> {
    let mut total = 0;
    while total < buffer.len() {
        match read_at(file, &mut buffer[total..], offset + total as u64) {
            Ok(0) => break,
            Ok(count) => total += count,
            Err(error) if error.kind() == ErrorKind::Interrupted => {}
            Err(error) if total == 0 => return Err(error),
            Err(_) => break,
        }
    }
    Ok(total)
}

fn read_header(file: &File) -> Option<[u8; HEADER_LENGTH]> {
    let mut header = [0; HEADER_LENGTH];
    read_full(file, &mut header, 0).ok()?;
    has_signature(&header).then_some(header)
}

pub fn is_scratch_name(name: &str) -> bool {
    SCRATCH_SUFFIXES.iter().any(|suffix| name.ends_with(suffix))
}

fn new_file(path: &Path) -> io::Result<File> {
    private(&mut OpenOptions::new()).write(true).create(true).truncate(true).open(path)
}

fn check_is_new(path: &str) -> io::Result<()> {
    fs::symlink_metadata(path).map_or(Ok(()), |_| Err(io::Error::from_raw_os_error(ALREADY_EXISTS)))
}

fn copy_to_new(mut source: &File, destination: &str) -> io::Result<()> {
    if !source.metadata()?.is_file() {
        return Err(io::Error::from_raw_os_error(INVALID_ARGUMENT));
    }
    if clone_file(source, destination) {
        return Ok(());
    }
    check_is_new(destination)?;
    source.rewind()?;
    replace_data(destination, |file| io::copy(&mut source, file).map(drop))
}

pub(crate) fn copy_new(source: &str, destination: &str) -> io::Result<()> {
    copy_to_new(&File::open(source)?, destination)
}

pub(crate) fn link_or_copy(source: &str, destination: &str) -> io::Result<()> {
    fs::hard_link(source, destination).or_else(|error| {
        if fs::symlink_metadata(destination).is_ok() || error.kind() == ErrorKind::NotFound {
            return Err(error);
        }
        replace_file(destination, |file| io::copy(&mut File::open(source)?, file).map(drop))
    })
}

pub(crate) fn move_new(source: &str, destination: &str) -> io::Result<()> {
    check_is_new(destination)?;
    match fs::rename(source, destination) {
        Err(error) if error.kind() == ErrorKind::CrossesDevices => {
            copy_new(source, destination).and_then(|()| fs::remove_file(source))
        }
        moved => moved,
    }
}

pub(crate) fn stage_file(
    temporary: &Path,
    path: &Path,
    write: impl FnOnce(&mut File) -> io::Result<()>,
) -> io::Result<()> {
    let mut file = new_file(temporary)?;
    let written = write(&mut file).and_then(|()| fs::rename(temporary, path));
    if written.is_err() {
        let _ = fs::remove_file(temporary);
    }
    written
}

pub(crate) fn replace_file(path: &str, write: impl FnOnce(&mut File) -> io::Result<()>) -> io::Result<()> {
    let temporary = format!("{path}.mbtmp");
    let _ = fs::remove_file(&temporary);
    stage_file(temporary.as_ref(), path.as_ref(), write)
}

fn replace_data(path: &str, write: impl FnOnce(&mut File) -> io::Result<()>) -> io::Result<()> {
    let path = Path::new(path);
    stage_file(&path.with_file_name(format!("{}.mbtmp", random_name()?)), path, write)
}

pub(crate) fn encrypted(keystream: &Keystream, data: &mut [u8], offset: u64) -> io::Result<()> {
    let applied = i64::try_from(offset).is_ok_and(|offset| keystream.apply(data, offset));
    applied.then_some(()).ok_or_else(|| io::Error::other("the cipher failed"))
}

impl MediaEncryption {
    pub fn new(configured_marker: PathBuf) -> Self {
        let is_configured = fs::symlink_metadata(&configured_marker).is_ok();
        let state = Mutex::new(State { is_configured, ..State::default() });
        Self { state, configured_marker: Some(configured_marker) }
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }

    fn change(&self, configures: bool, change: impl FnOnce(&mut State)) {
        let mut state = self.state();
        change(&mut state);
        let is_first = configures && !state.is_configured;
        state.is_configured |= configures;
        drop(state);
        if let Some(marker) = self.configured_marker.as_ref().filter(|_| is_first) {
            let _ = OpenOptions::new().append(true).create(true).open(marker);
        }
    }

    pub fn set_key_provider(&self, provider: Option<KeyProvider>) {
        self.change(provider.is_some(), |state| {
            state.key_provider = provider;
            state.generation += 1;
            state.cipher = None;
        });
    }

    pub fn key_provider(&self) -> Option<KeyProvider> {
        self.state().key_provider.clone()
    }

    pub fn set_encrypts_writes(&self, encrypts: bool) {
        self.change(encrypts, |state| state.encrypts_writes = encrypts);
    }

    pub fn is_configured(&self) -> bool {
        self.state().is_configured
    }

    pub fn cipher(&self) -> Option<Arc<MediaCipher>> {
        let (provider, generation) = {
            let state = self.state();
            if state.cipher.is_some() {
                return state.cipher.clone();
            }
            (state.key_provider.clone()?, state.generation)
        };
        let cipher = Arc::new(MediaCipher::new(&provider()?));
        let mut state = self.state();
        if state.generation == generation {
            state.cipher = Some(cipher.clone());
        }
        Some(cipher)
    }

    pub fn write_cipher(&self) -> Option<Arc<MediaCipher>> {
        let encrypts = self.state().encrypts_writes;
        encrypts.then(|| self.cipher()).flatten()
    }

    pub fn content_size(&self, path: &str) -> Option<u64> {
        let size = fs::metadata(path).ok()?.len();
        let content = size.checked_sub(HEADER_LENGTH as u64).filter(|_| self.is_configured());
        let is_encrypted = || File::open(path).is_ok_and(|file| read_header(&file).is_some());
        Some(content.filter(|_| is_encrypted()).unwrap_or(size))
    }

    pub fn open(&self, path: &str) -> Opened {
        File::open(path).map_or(Opened::Missing, |file| self.open_file(file))
    }

    pub(crate) fn open_file(&self, file: File) -> Opened {
        let Ok(size) = file.metadata().map(|metadata| metadata.len()) else { return Opened::Missing };
        let Some(header) = self.is_configured().then_some(&file).and_then(read_header) else {
            return Opened::Reader(MediaReader { file, content_size: size, keystream: None });
        };
        let Some(keystream) = self.cipher().and_then(|cipher| cipher.keystream(&header)) else {
            return Opened::Unavailable;
        };
        let content_size = size.saturating_sub(HEADER_LENGTH as u64);
        Opened::Reader(MediaReader { file, content_size, keystream: Some(keystream) })
    }

    pub fn write(&self, data: Vec<u8>, path: &str) -> io::Result<()> {
        match self.write_cipher() {
            Some(cipher) => write_encrypted(data, path, &cipher, true),
            None => replace_data(path, |file| file.write_all(&data)),
        }
    }

    pub fn overwrite(&self, data: Vec<u8>, path: &str) -> io::Result<()> {
        match self.write_cipher() {
            Some(cipher) => write_encrypted(data, path, &cipher, false),
            None => fs::write(path, data),
        }
    }

    pub fn copy_in(&self, source: &str, path: &str) -> io::Result<()> {
        match self.write_cipher() {
            Some(cipher) => encrypt_new(source, path, &cipher),
            None => copy_new(source, path),
        }
    }

    pub fn move_in(&self, source: &str, path: &str) -> io::Result<()> {
        match self.write_cipher() {
            Some(cipher) => encrypt_new(source, path, &cipher).and_then(|()| fs::remove_file(source)),
            None => move_new(source, path),
        }
    }

    pub fn decrypt_file(&self, source: &str, destination: &str) -> io::Result<()> {
        let Opened::Reader(reader) = self.open(source) else { return Err(ErrorKind::NotFound.into()) };
        let mut file = new_file(destination.as_ref())?;
        let written = reader.copy_content(&mut file);
        if written.is_err() {
            let _ = fs::remove_file(destination);
        }
        written
    }
}

pub fn write_encrypted(mut data: Vec<u8>, path: &str, cipher: &MediaCipher, atomic: bool) -> io::Result<()> {
    let (header, keystream) = cipher.new_header();
    encrypted(&keystream, &mut data, 0)?;
    let write = |file: &mut File| file.write_all(&header).and_then(|()| file.write_all(&data));
    match atomic {
        true => replace_data(path, write),
        false => write(&mut File::create(path)?),
    }
}

pub fn encrypt_file(source: &str, destination: &str, cipher: &MediaCipher) -> io::Result<()> {
    let source = File::open(source)?;
    replace_file(destination, |file| copy_encrypted(&source, file, cipher))
}

fn encrypt_new(source: &str, destination: &str, cipher: &MediaCipher) -> io::Result<()> {
    let source = File::open(source)?;
    replace_data(destination, |file| copy_encrypted(&source, file, cipher))
}

fn copy_encrypted(source: &File, file: &mut File, cipher: &MediaCipher) -> io::Result<()> {
    let (header, keystream) = cipher.new_header();
    file.write_all(&header)?;
    let mut buffer = vec![0; CHUNK];
    let mut offset = 0;
    loop {
        let count = read_full(source, &mut buffer, offset)?;
        encrypted(&keystream, &mut buffer[..count], offset)?;
        file.write_all(&buffer[..count])?;
        offset += count as u64;
        if count < CHUNK {
            return file.sync_all();
        }
    }
}

pub fn write_marker(marker: &[u8], path: &str) -> io::Result<()> {
    replace_file(path, |file| file.write_all(marker))
}

pub fn migration_watermark(folder: &str, cipher: &MediaCipher, now: i64) -> Option<i64> {
    let marker = fs::read(format!("{folder}/{MIGRATED_MARKER_NAME}")).ok()?;
    cipher.watermark(Marker::Migrated, &marker).filter(|watermark| *watermark <= now)
}

pub fn write_migration_watermark(folder: &str, cipher: &MediaCipher, watermark: i64) -> io::Result<()> {
    write_marker(&cipher.marker(Marker::Migrated, watermark), &format!("{folder}/{MIGRATED_MARKER_NAME}"))
}

impl MediaReader {
    pub(crate) fn plain(file: File) -> io::Result<Self> {
        let content_size = file.metadata()?.len();
        Ok(Self { file, content_size, keystream: None })
    }

    pub(crate) fn encrypting(mut file: File, cipher: &MediaCipher) -> io::Result<Self> {
        let (header, keystream) = cipher.new_header();
        file.write_all(&header)?;
        Ok(Self { file, content_size: 0, keystream: Some(keystream) })
    }

    pub fn content_size(&self) -> u64 {
        self.content_size
    }

    pub fn is_encrypted(&self) -> bool {
        self.keystream.is_some()
    }

    pub fn read(&self, buffer: &mut [u8], offset: i64) -> io::Result<usize> {
        let Ok(position) = u64::try_from(offset) else { return Ok(0) };
        let start = if self.is_encrypted() { HEADER_LENGTH as u64 } else { 0 };
        let count = read_full(&self.file, buffer, start + position)?;
        if let Some(keystream) = &self.keystream {
            encrypted(keystream, &mut buffer[..count], position)?;
        }
        Ok(count)
    }

    pub fn read_padded(&self, offset: i64, count: usize) -> Vec<u8> {
        let mut data = vec![0; count];
        let read = self.read(&mut data, offset).unwrap_or(0);
        data[read..].fill(0);
        data
    }

    pub fn read_all(&self) -> Option<Vec<u8>> {
        self.read_part(0, i64::MAX)
    }

    pub fn read_part(&self, offset: i64, count: i64) -> Option<Vec<u8>> {
        let size = i64::try_from(self.content_size).ok()?;
        let start = offset.clamp(0, size);
        let end = offset.saturating_add(count.max(0)).clamp(start, size);
        let mut data = vec![0; usize::try_from(end - start).ok()?];
        let read = self.read(&mut data, start).ok()?;
        (read == data.len()).then_some(data)
    }

    pub(crate) fn copy_content(&self, file: &mut File) -> io::Result<()> {
        let mut buffer = vec![0; CHUNK];
        let mut offset = 0;
        while offset < self.content_size {
            let count = (self.content_size - offset).min(CHUNK as u64) as usize;
            if self.read(&mut buffer[..count], offset as i64)? != count {
                return Err(ErrorKind::UnexpectedEof.into());
            }
            file.write_all(&buffer[..count])?;
            offset += count as u64;
        }
        Ok(())
    }

    pub fn copy_plain_file(&self, destination: &str) -> io::Result<()> {
        if self.is_encrypted() {
            return Err(io::Error::from_raw_os_error(INVALID_ARGUMENT));
        }
        copy_to_new(&self.file, destination)
    }
}

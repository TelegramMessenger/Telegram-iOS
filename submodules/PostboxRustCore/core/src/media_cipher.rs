use std::cell::RefCell;
use std::fs::{self, File, OpenOptions};
use std::io::{self, Read, Write};
use std::os::unix::fs::{FileExt, OpenOptionsExt};
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, PoisonError};

use postbox_sqlite::crypto::{hmac_sha256, random_bytes, AesCtr};

use crate::media_file_map::FileMap;

pub const HEADER_SIZE: usize = 64;

pub(crate) const SIGNATURE_SIZE: usize = 8;

const MAGIC: &[u8; SIGNATURE_SIZE] = b"TGMBENC1";
const FORMAT_VERSION: u8 = 1;
const MARKER_VERSION: u8 = 1;
const MARKER_SIZE: usize = 56;
const CHUNK: usize = 1024 * 1024;

pub(crate) fn with_suffix(path: &Path, suffix: &str) -> PathBuf {
    let mut path = path.as_os_str().to_owned();
    path.push(suffix);
    path.into()
}

#[derive(Clone, PartialEq, Eq)]
pub struct MediaKey {
    pub id: u32,
    pub key: [u8; 32],
}

pub struct Keystream {
    key: [u8; 32],
    iv: [u8; 16],
    current: RefCell<Option<(AesCtr, u64)>>,
}

impl Keystream {
    pub fn new(key: [u8; 32], iv: [u8; 16]) -> Self {
        Self { key, iv, current: RefCell::default() }
    }

    fn first_counter(&self) -> u64 {
        u64::from_be_bytes(std::array::from_fn(|index| self.iv[8 + index]))
    }

    fn cipher_at(&self, offset: u64) -> Option<AesCtr> {
        let mut counter = self.iv;
        counter[8..].copy_from_slice(&self.first_counter().wrapping_add(offset / 16).to_be_bytes());
        let mut cipher = AesCtr::new(&self.key, &counter)?;
        cipher.apply(&mut [0; 16][..(offset % 16) as usize]).then_some(cipher)
    }

    pub fn apply(&self, bytes: &mut [u8], offset: u64) -> bool {
        let wrap = ((1 << 64) - u128::from(self.first_counter())) * 16;
        let before_wrap = wrap.saturating_sub(offset.into());
        if before_wrap > 0 && before_wrap < bytes.len() as u128 {
            let (head, tail) = bytes.split_at_mut(before_wrap as usize);
            return self.apply(head, offset) && self.apply(tail, wrap as u64);
        }
        if bytes.is_empty() {
            return true;
        }
        let mut current = self.current.borrow_mut();
        let ready = current.take().filter(|(_, position)| *position == offset && wrap != u128::from(offset));
        let Some(mut cipher) = ready.map(|(cipher, _)| cipher).or_else(|| self.cipher_at(offset)) else {
            return false;
        };
        let is_applied = cipher.apply(bytes);
        if is_applied {
            *current = Some((cipher, offset + bytes.len() as u64));
        }
        is_applied
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum MarkerKind {
    Migrated,
    Unreadable,
}

impl MarkerKind {
    fn magic(self) -> &'static [u8; SIGNATURE_SIZE] {
        match self {
            Self::Migrated => b"TGMBMIG1",
            Self::Unreadable => b"TGMBUNR1",
        }
    }
}

fn is_same_code(code: &[u8; 32], other: &[u8]) -> bool {
    code.iter().zip(other).fold(0, |difference, (a, b)| difference | (a ^ b)) == 0
}

pub struct FileCipher {
    key_id: u32,
    content_key: [u8; 32],
    header_key: [u8; 32],
    marker_key: [u8; 32],
}

impl FileCipher {
    pub fn new(key: &MediaKey) -> Self {
        Self {
            key_id: key.id,
            content_key: hmac_sha256(&key.key, b"telegram.mediabox.v1.content"),
            header_key: hmac_sha256(&key.key, b"telegram.mediabox.v1.header"),
            marker_key: hmac_sha256(&key.key, b"telegram.mediabox.v1.migration"),
        }
    }

    pub fn marker(&self, kind: MarkerKind, watermark: i64) -> [u8; MARKER_SIZE] {
        let mut marker = [0; MARKER_SIZE];
        marker[..8].copy_from_slice(kind.magic());
        marker[8..10].copy_from_slice(&[MARKER_VERSION, FORMAT_VERSION]);
        marker[12..16].copy_from_slice(&self.key_id.to_le_bytes());
        marker[16..24].copy_from_slice(&watermark.to_le_bytes());
        let code = hmac_sha256(&self.marker_key, &marker[..24]);
        marker[24..].copy_from_slice(&code);
        marker
    }

    pub fn read_marker(&self, kind: MarkerKind, bytes: &[u8]) -> Option<i64> {
        let marker: &[u8; MARKER_SIZE] = bytes.try_into().ok()?;
        let is_known = marker[..8] == *kind.magic()
            && marker[8..12] == [MARKER_VERSION, FORMAT_VERSION, 0, 0]
            && marker[12..16] == self.key_id.to_le_bytes();
        let is_genuine = is_same_code(&hmac_sha256(&self.marker_key, &marker[..24]), &marker[24..]);
        (is_known && is_genuine).then(|| i64::from_le_bytes(std::array::from_fn(|index| marker[16 + index])))
    }

    pub fn new_header(&self) -> ([u8; HEADER_SIZE], Keystream) {
        let mut iv = random_bytes::<16>();
        iv[8] &= 0x7f;
        let mut header = [0; HEADER_SIZE];
        header[..8].copy_from_slice(MAGIC);
        header[8] = FORMAT_VERSION;
        header[12..16].copy_from_slice(&self.key_id.to_le_bytes());
        header[16..32].copy_from_slice(&iv);
        let code = hmac_sha256(&self.header_key, &header[..32]);
        header[32..].copy_from_slice(&code);
        (header, Keystream::new(self.content_key, iv))
    }

    pub fn keystream(&self, header: &[u8; HEADER_SIZE]) -> Option<Keystream> {
        let is_known = header[..8] == *MAGIC
            && header[8..12] == [FORMAT_VERSION, 0, 0, 0]
            && header[12..16] == self.key_id.to_le_bytes();
        let code = hmac_sha256(&self.header_key, &header[..32]);
        (is_known && is_same_code(&code, &header[32..]))
            .then(|| Keystream::new(self.content_key, header[16..32].try_into().unwrap()))
    }
}

pub(crate) enum FileFormat {
    Plain,
    Encrypted(Keystream),
    Unavailable,
}

pub(crate) fn read_up_to(file: &File, bytes: &mut [u8], offset: u64) -> io::Result<usize> {
    let mut total = 0;
    while total < bytes.len() {
        match file.read_at(&mut bytes[total..], offset + total as u64) {
            Ok(0) => break,
            Ok(count) => total += count,
            Err(error) if error.kind() == io::ErrorKind::Interrupted => {}
            Err(error) if total == 0 => return Err(error),
            Err(_) => break,
        }
    }
    Ok(total)
}

fn read_header(file: &File) -> Option<[u8; HEADER_SIZE]> {
    let mut header = [0; HEADER_SIZE];
    let count = read_up_to(file, &mut header, 0).ok()?;
    header[count..].fill(0);
    header.starts_with(MAGIC).then_some(header)
}

type KeyProvider = Box<dyn Fn() -> Option<MediaKey> + Send + Sync>;

#[derive(Default)]
pub struct MediaEncryption {
    key_provider: Option<KeyProvider>,
    encrypts_writes: bool,
    cipher: Mutex<Option<Arc<FileCipher>>>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReadFailure {
    Missing,
    Unavailable,
}

impl MediaEncryption {
    pub fn new(key_provider: impl Fn() -> Option<MediaKey> + Send + Sync + 'static, encrypts_writes: bool) -> Self {
        Self { key_provider: Some(Box::new(key_provider)), encrypts_writes, cipher: Mutex::default() }
    }

    pub fn is_configured(&self) -> bool {
        self.key_provider.is_some()
    }

    pub fn cipher(&self) -> Option<Arc<FileCipher>> {
        let stored = || self.cipher.lock().unwrap_or_else(PoisonError::into_inner);
        if let Some(cipher) = stored().clone() {
            return Some(cipher);
        }
        let key = self.key_provider.as_ref()?()?;
        Some(stored().get_or_insert_with(|| Arc::new(FileCipher::new(&key))).clone())
    }

    pub fn write_cipher(&self) -> Option<Arc<FileCipher>> {
        self.cipher().filter(|_| self.encrypts_writes)
    }

    pub(crate) fn format(&self, file: &File) -> FileFormat {
        let Some(header) = self.is_configured().then(|| read_header(file)).flatten() else {
            return FileFormat::Plain;
        };
        let keystream = self.cipher().and_then(|cipher| cipher.keystream(&header));
        keystream.map_or(FileFormat::Unavailable, FileFormat::Encrypted)
    }

    pub fn open(&self, path: &Path) -> Result<MediaReader, ReadFailure> {
        let file = File::open(path).map_err(|_| ReadFailure::Missing)?;
        let size = file.metadata().map_err(|_| ReadFailure::Missing)?.len();
        match self.format(&file) {
            FileFormat::Plain => Ok(MediaReader { file, size, keystream: None }),
            FileFormat::Encrypted(keystream) => {
                let size = size.saturating_sub(HEADER_SIZE as u64);
                Ok(MediaReader { file, size, keystream: Some(keystream) })
            }
            FileFormat::Unavailable => Err(ReadFailure::Unavailable),
        }
    }

    pub fn content_size(&self, path: &Path) -> Option<u64> {
        let size = fs::metadata(path).ok()?.len();
        let is_sealed = || File::open(path).is_ok_and(|file| read_header(&file).is_some());
        let header = if self.is_configured() && is_sealed() { HEADER_SIZE as u64 } else { 0 };
        Some(size.saturating_sub(header))
    }
}

impl FileCipher {
    pub fn write(&self, source: &mut dyn Read, destination: &Path) -> io::Result<()> {
        let temporary = with_suffix(destination, ".mbtmp");
        let _ = fs::remove_file(&temporary);
        let result = self.write_new(source, &temporary).and_then(|()| fs::rename(&temporary, destination));
        if result.is_err() {
            let _ = fs::remove_file(&temporary);
        }
        result
    }

    pub fn write_parts(&self, source: &File, map: &FileMap, destination: &Path) -> io::Result<()> {
        let size = source.metadata()?.len();
        let file = create_private(destination)?;
        let (header, keystream) = self.new_header();
        file.write_all_at(&header, 0)?;
        let mut chunk = vec![0; CHUNK];
        for range in map.ranges().as_slice() {
            let (mut offset, end) = (range.start as u64, size.min(range.end as u64));
            while offset < end {
                let part = &mut chunk[..(end - offset).min(CHUNK as u64) as usize];
                source.read_exact_at(part, offset)?;
                encrypt(&keystream, part, offset)?;
                file.write_all_at(part, HEADER_SIZE as u64 + offset)?;
                offset += part.len() as u64;
            }
        }
        file.set_len(HEADER_SIZE as u64 + size)?;
        file.sync_all()
    }

    fn write_new(&self, source: &mut dyn Read, path: &Path) -> io::Result<()> {
        let mut file = create_private(path)?;
        let (header, keystream) = self.new_header();
        file.write_all(&header)?;
        let mut chunk = vec![0; CHUNK];
        let mut offset = 0;
        loop {
            let count = source.read(&mut chunk)?;
            if count == 0 {
                return file.sync_all();
            }
            encrypt(&keystream, &mut chunk[..count], offset)?;
            file.write_all(&chunk[..count])?;
            offset += count as u64;
        }
    }
}

pub(crate) fn create_private(path: &Path) -> io::Result<File> {
    OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(path)
}

pub(crate) fn encrypt(keystream: &Keystream, bytes: &mut [u8], offset: u64) -> io::Result<()> {
    if keystream.apply(bytes, offset) {
        Ok(())
    } else {
        Err(io::Error::other("the cipher failed"))
    }
}

pub struct MediaReader {
    file: File,
    size: u64,
    keystream: Option<Keystream>,
}

impl MediaReader {
    pub fn size(&self) -> u64 {
        self.size
    }

    pub fn is_encrypted(&self) -> bool {
        self.keystream.is_some()
    }

    pub fn read_at(&self, bytes: &mut [u8], offset: u64) -> io::Result<usize> {
        let header = if self.is_encrypted() { HEADER_SIZE as u64 } else { 0 };
        let count = read_up_to(&self.file, bytes, header + offset)?;
        if let Some(keystream) = &self.keystream {
            encrypt(keystream, &mut bytes[..count], offset)?;
        }
        Ok(count)
    }

    pub fn read_padded(&self, offset: i64, count: usize) -> Vec<u8> {
        let mut bytes = vec![0; count];
        let count = u64::try_from(offset).map_or(0, |offset| self.read_at(&mut bytes, offset).unwrap_or(0));
        bytes[count..].fill(0);
        bytes
    }

    pub fn read(&self, offset: u64, count: u64) -> Option<Vec<u8>> {
        let start = offset.min(self.size);
        let count = usize::try_from(count.min(self.size - start)).ok()?;
        let mut bytes = vec![0; count];
        self.read_at(&mut bytes, start).is_ok_and(|read| read == count).then_some(bytes)
    }

    pub fn read_all(&self) -> Option<Vec<u8>> {
        self.read(0, self.size)
    }

    pub(crate) fn file(&self) -> &File {
        &self.file
    }

    pub(crate) fn copy_to(&self, destination: &mut File) -> io::Result<()> {
        let mut offset = 0;
        while offset < self.size {
            let bytes = self.read(offset, CHUNK as u64).ok_or(io::ErrorKind::UnexpectedEof)?;
            destination.write_all(&bytes)?;
            offset += bytes.len() as u64;
        }
        Ok(())
    }
}

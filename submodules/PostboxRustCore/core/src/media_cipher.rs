use postbox_sqlite::crypto::{aes256_ctr, fill_random, hmac_sha256};

use crate::metadata::MediaEncryptionKey;

pub const HEADER_LENGTH: usize = 64;
pub(crate) const SIGNATURE_LENGTH: usize = 8;
const SIGNATURE: [u8; SIGNATURE_LENGTH] = *b"TGMBENC1";
const VERSION: u8 = 1;
const MARKER_VERSION: u8 = 1;
const MARKER_LENGTH: usize = 56;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Marker {
    Migrated,
    UnreadableScanned,
}

impl Marker {
    fn signature(self) -> &'static [u8; 8] {
        match self {
            Self::Migrated => b"TGMBMIG1",
            Self::UnreadableScanned => b"TGMBUNR1",
        }
    }
}

pub fn has_signature(file: &[u8]) -> bool {
    file.starts_with(&SIGNATURE)
}

pub struct Keystream {
    key: [u8; 32],
    iv: [u8; 16],
}

impl Keystream {
    pub fn new(key: [u8; 32], iv: [u8; 16]) -> Self {
        Self { key, iv }
    }

    pub fn apply(&self, data: &mut [u8], offset: i64) -> bool {
        let Ok(mut position) = u64::try_from(offset) else { return data.is_empty() };
        let (high, low) = self.iv.split_at(8);
        let first = u64::from_be_bytes(low.try_into().expect("half of the counter"));
        let mut rest = data;
        while !rest.is_empty() {
            let block = first.wrapping_add(position / 16);
            let skip = (position % 16) as usize;
            let until_wrap = (u128::from(u64::MAX - block) + 1) * 16 - skip as u128;
            let count = usize::try_from(until_wrap).map_or(rest.len(), |left| left.min(rest.len()));
            let (part, later) = rest.split_at_mut(count);
            let mut counter = [0; 16];
            counter[..8].copy_from_slice(high);
            counter[8..].copy_from_slice(&block.to_be_bytes());
            if !aes256_ctr(&self.key, &counter, skip, part) {
                return false;
            }
            position += count as u64;
            rest = later;
        }
        true
    }
}

pub struct MediaCipher {
    key_id: u32,
    content_key: [u8; 32],
    header_key: [u8; 32],
    marker_key: [u8; 32],
}

fn equal(first: &[u8], second: &[u8; 32]) -> bool {
    first.len() == second.len() && first.iter().zip(second).fold(0, |all, (one, other)| all | (one ^ other)) == 0
}

fn sealed<const LENGTH: usize>(key: &[u8; 32], body: &[u8]) -> [u8; LENGTH] {
    let mut result = [0; LENGTH];
    let (start, end) = result.split_at_mut(body.len());
    start.copy_from_slice(body);
    end.copy_from_slice(&hmac_sha256(key, body));
    result
}

fn unsealed<'a>(key: &[u8; 32], length: usize, prefix: &[u8; 16], sealed: &'a [u8]) -> Option<&'a [u8]> {
    let (body, code) = sealed.get(..length)?.split_at(length - 32);
    let body = body.strip_prefix(prefix).filter(|_| equal(code, &hmac_sha256(key, body)))?;
    Some(body)
}

impl MediaCipher {
    pub fn new(key: &MediaEncryptionKey) -> Self {
        let derived = |purpose: &str| hmac_sha256(&key.key, format!("telegram.mediabox.v1.{purpose}").as_bytes());
        Self {
            key_id: key.id,
            content_key: derived("content"),
            header_key: derived("header"),
            marker_key: derived("migration"),
        }
    }

    pub fn key_id(&self) -> u32 {
        self.key_id
    }

    fn prefix(&self, signature: &[u8; 8], versions: [u8; 4]) -> [u8; 16] {
        let mut prefix = [0; 16];
        prefix[..8].copy_from_slice(signature);
        prefix[8..12].copy_from_slice(&versions);
        prefix[12..].copy_from_slice(&self.key_id.to_le_bytes());
        prefix
    }

    fn header_prefix(&self) -> [u8; 16] {
        self.prefix(&SIGNATURE, [VERSION, 0, 0, 0])
    }

    fn marker_prefix(&self, marker: Marker) -> [u8; 16] {
        self.prefix(marker.signature(), [MARKER_VERSION, VERSION, 0, 0])
    }

    pub fn new_header(&self) -> ([u8; HEADER_LENGTH], Keystream) {
        let mut iv = [0; 16];
        assert!(fill_random(&mut iv), "no random bytes");
        iv[8] &= 0x7f;
        let header = sealed(&self.header_key, &[self.header_prefix(), iv].concat());
        (header, Keystream::new(self.content_key, iv))
    }

    pub fn keystream(&self, header: &[u8]) -> Option<Keystream> {
        let iv = unsealed(&self.header_key, HEADER_LENGTH, &self.header_prefix(), header)?;
        Some(Keystream::new(self.content_key, iv.try_into().ok()?))
    }

    pub fn marker(&self, marker: Marker, watermark: i64) -> [u8; MARKER_LENGTH] {
        sealed(&self.marker_key, &[&self.marker_prefix(marker)[..], &watermark.to_le_bytes()].concat())
    }

    pub fn watermark(&self, marker: Marker, bytes: &[u8]) -> Option<i64> {
        let bytes = Some(bytes).filter(|bytes| bytes.len() == MARKER_LENGTH)?;
        let watermark = unsealed(&self.marker_key, MARKER_LENGTH, &self.marker_prefix(marker), bytes)?;
        Some(i64::from_le_bytes(watermark.try_into().ok()?))
    }
}

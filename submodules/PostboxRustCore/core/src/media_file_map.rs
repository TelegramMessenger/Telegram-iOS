use std::fs::{self, OpenOptions};
use std::io;
use std::ops::Range;
use std::os::unix::fs::FileExt;
use std::path::Path;

use crate::buffer::Reader;
use crate::byte_ranges::ByteRanges;

const WIDE_FORMAT: u32 = 0x7bac_1487;

#[derive(Debug, Clone, Default, PartialEq)]
pub struct FileMap {
    ranges: ByteRanges,
    size: Option<i64>,
    pub(crate) progress: Option<f32>,
}

fn checksum(bytes: &[u8]) -> u32 {
    !bytes.iter().fold(u32::MAX, |sum, byte| {
        (0..8).fold(sum ^ u32::from(*byte), |sum, _| (sum >> 1) ^ if sum & 1 == 0 { 0 } else { 0xedb8_8320 })
    })
}

impl FileMap {
    pub fn read(path: &Path) -> Option<Self> {
        let bytes = fs::read(path).ok()?;
        let is_wide = Reader::new(&bytes).u32()? == WIDE_FORMAT;
        let mut reader = Reader::new(&bytes[if is_wide { 4 } else { 0 }..]);
        let sum = reader.u32()?;
        let count = usize::try_from(reader.i32()?).ok()?;
        let width = if is_wide { 8 } else { 4 };
        let payload = reader.take(count.checked_mul(2)?.checked_add(1)?.checked_mul(width)?)?;
        if checksum(payload) != sum {
            return None;
        }
        let mut payload = Reader::new(payload);
        let mut number = || if is_wide { payload.i64() } else { payload.i32().map(i64::from) };
        let size = number()?;
        let mut ranges = ByteRanges::default();
        for _ in 0..count {
            let (start, length) = (number()?, number()?);
            if start < 0 || length < 0 {
                return None;
            }
            ranges.insert(start..start.checked_add(length)?);
        }
        Some(Self { ranges, size: Some(size).filter(|size| *size >= 0), progress: None })
    }

    pub fn write(&self, path: &Path) -> io::Result<()> {
        let mut payload = self.size.unwrap_or(-1).to_le_bytes().to_vec();
        for range in self.ranges.as_slice() {
            payload.extend_from_slice(&range.start.to_le_bytes());
            payload.extend_from_slice(&(range.end - range.start).to_le_bytes());
        }
        let count = self.ranges.as_slice().len() as u32;
        let head = [WIDE_FORMAT, checksum(&payload), count].map(u32::to_le_bytes).concat();
        let file = OpenOptions::new().write(true).create(true).truncate(false).open(path)?;
        file.write_all_at(&[head, payload].concat(), 0)
    }

    pub fn ranges(&self) -> &ByteRanges {
        &self.ranges
    }

    pub fn size(&self) -> Option<i64> {
        self.size
    }

    pub fn stored(&self) -> i64 {
        self.ranges.length()
    }

    pub fn is_full(&self) -> bool {
        self.size == Some(self.stored())
    }

    pub fn fill(&mut self, range: Range<i64>) {
        self.ranges.insert(range);
    }

    pub fn set_size(&mut self, size: i64) -> bool {
        let is_changed = self.size != Some(size);
        self.size = Some(size);
        is_changed
    }

    pub fn contains(&self, range: &Range<i64>) -> bool {
        let end = range.end.min(self.size.unwrap_or(i64::MAX));
        self.ranges.contains(&(range.start.min(end)..end))
    }
}

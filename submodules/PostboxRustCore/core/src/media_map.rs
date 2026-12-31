use std::fs::{File, OpenOptions};
use std::io::{self, BufReader, ErrorKind, Read};
use std::iter;
use std::mem;
use std::ops::Range;
use std::os::unix::fs::{FileExt, OpenOptionsExt};

const SIGNATURE: u32 = 0x7bac_1487;

#[derive(Debug, Clone, Default, PartialEq)]
pub struct MediaMap {
    ranges: Vec<Range<i64>>,
    truncated_at: Option<i64>,
    progress: Option<f32>,
}

fn add_to_checksum(checksum: u32, bytes: &[u8]) -> u32 {
    bytes.iter().fold(checksum, |checksum, byte| {
        (0..8).fold(checksum ^ u32::from(*byte), |value, _| (value >> 1) ^ (0xedb8_8320 & (value & 1).wrapping_neg()))
    })
}

fn invalid() -> io::Error {
    ErrorKind::InvalidData.into()
}

struct Payload<R> {
    input: R,
    checksum: u32,
    is_wide: bool,
}

impl<R: Read> Payload<R> {
    fn number(&mut self) -> io::Result<i64> {
        let mut bytes = [0; 8];
        let bytes = &mut bytes[..if self.is_wide { 8 } else { 4 }];
        self.input.read_exact(bytes)?;
        self.checksum = add_to_checksum(self.checksum, bytes);
        Ok(match *bytes {
            [a, b, c, d] => i32::from_le_bytes([a, b, c, d]).into(),
            _ => i64::from_le_bytes((&*bytes).try_into().expect("eight bytes")),
        })
    }
}

impl MediaMap {
    pub fn read(path: &str) -> io::Result<Self> {
        let mut input = BufReader::new(File::open(path)?);
        let mut number = || {
            let mut bytes = [0; 4];
            input.read_exact(&mut bytes).map(|()| u32::from_le_bytes(bytes))
        };
        let first = number()?;
        let is_wide = first == SIGNATURE;
        let checksum = if is_wide { number()? } else { first };
        let count = i32::try_from(number()?).map_err(|_| invalid())?;
        let mut payload = Payload { input, checksum: u32::MAX, is_wide };
        let truncated_at = Some(payload.number()?).filter(|size| *size >= 0);
        let mut map = Self { truncated_at, ..Self::default() };
        for _ in 0..count {
            let (start, length) = (payload.number()?, payload.number()?);
            let end = start.checked_add(length).filter(|end| *end > start).ok_or_else(invalid)?;
            map.fill(start..end);
        }
        (checksum == !payload.checksum).then_some(map).ok_or_else(invalid)
    }

    pub fn write(&self, path: &str) -> io::Result<()> {
        let mut payload = self.truncated_at.unwrap_or(-1).to_le_bytes().to_vec();
        for range in &self.ranges {
            payload.extend(range.start.to_le_bytes());
            payload.extend((range.end - range.start).to_le_bytes());
        }
        let checksum = !add_to_checksum(u32::MAX, &payload);
        let count = u32::try_from(self.ranges.len()).map_err(|_| invalid())?;
        let mut data = [SIGNATURE, checksum, count].map(u32::to_le_bytes).concat();
        data.extend(payload);
        let file = OpenOptions::new().write(true).create(true).truncate(false).mode(0o600).open(path)?;
        file.write_all_at(&data, 0)
    }

    pub fn ranges(&self) -> &[Range<i64>] {
        &self.ranges
    }

    pub fn stored_size(&self) -> i64 {
        self.ranges.iter().map(|range| range.end - range.start).sum()
    }

    pub fn truncated_at(&self) -> Option<i64> {
        self.truncated_at
    }

    pub fn progress(&self) -> Option<f32> {
        self.progress
    }

    pub fn fill(&mut self, range: Range<i64>) {
        if range.is_empty() {
            return;
        }
        let first = self.ranges.partition_point(|other| other.end < range.start);
        let last = self.ranges.partition_point(|other| other.start <= range.end);
        let touching = &self.ranges[first..last];
        let start = touching.first().map_or(range.start, |other| other.start.min(range.start));
        let end = touching.last().map_or(range.end, |other| other.end.max(range.end));
        self.ranges.splice(first..last, iter::once(start..end));
    }

    pub fn truncate(&mut self, size: i64) {
        self.truncated_at = Some(size);
    }

    pub fn set_progress(&mut self, progress: f32) {
        self.progress = Some(progress);
    }

    pub fn reset(&mut self) {
        *self = Self::default();
    }

    pub fn stored(&self, range: Range<i64>) -> impl Iterator<Item = Range<i64>> + '_ {
        let first = self.ranges.partition_point(|other| other.end <= range.start);
        let part = move |other: &Range<i64>| other.start.max(range.start)..other.end.min(range.end);
        self.ranges[first..].iter().map(part).take_while(|part| !part.is_empty())
    }

    pub fn missing(&self, range: Range<i64>) -> Vec<Range<i64>> {
        let ends = self.stored(range.clone()).chain(iter::once(range.end..range.end));
        let gaps = ends.scan(range.start, |start, part| Some(mem::replace(start, part.end)..part.start));
        gaps.filter(|gap| !gap.is_empty()).collect()
    }

    pub fn stored_part(&self, range: Range<i64>) -> Option<Range<i64>> {
        let end = self.truncated_at.map_or(range.end, |size| size.min(range.end));
        let part = range.start.min(end)..end;
        let holder = self.ranges.partition_point(|other| other.end < part.end);
        let is_stored = self.ranges.get(holder).is_some_and(|other| other.start <= part.start);
        (part.is_empty() || is_stored).then_some(part)
    }
}

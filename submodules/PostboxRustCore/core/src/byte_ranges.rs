use std::ops::Range;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ByteRanges(Vec<Range<i64>>);

impl From<Range<i64>> for ByteRanges {
    fn from(range: Range<i64>) -> Self {
        Self(if range.is_empty() { Vec::new() } else { vec![range] })
    }
}

impl ByteRanges {
    pub fn as_slice(&self) -> &[Range<i64>] {
        &self.0
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn length(&self) -> i64 {
        self.0.iter().map(|range| range.end - range.start).sum()
    }

    pub fn end(&self) -> Option<i64> {
        self.0.last().map(|range| range.end)
    }

    pub fn contains(&self, range: &Range<i64>) -> bool {
        range.is_empty() || self.0.iter().any(|own| own.start <= range.start && range.end <= own.end)
    }

    pub fn insert(&mut self, range: Range<i64>) {
        if range.is_empty() {
            return;
        }
        let first = self.0.partition_point(|own| own.end < range.start);
        let last = self.0.partition_point(|own| own.start <= range.end);
        let start = self.0[first..last].first().map_or(range.start, |own| own.start.min(range.start));
        let end = self.0[first..last].last().map_or(range.end, |own| own.end.max(range.end));
        self.0.splice(first..last, std::iter::once(start..end));
    }

    pub fn without(&self, other: &Self) -> Self {
        let mut rest = Vec::new();
        for range in &self.0 {
            let mut start = range.start;
            for hole in other.0.iter().filter(|hole| hole.end > range.start && hole.start < range.end) {
                if hole.start > start {
                    rest.push(start..hole.start);
                }
                start = hole.end;
            }
            if start < range.end {
                rest.push(start..range.end);
            }
        }
        Self(rest)
    }
}

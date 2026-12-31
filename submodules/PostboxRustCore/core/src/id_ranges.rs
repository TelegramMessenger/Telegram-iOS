use std::collections::BTreeMap;

use crate::ids::IdRange;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct IdRanges(BTreeMap<i64, i64>);

impl IdRanges {
    pub fn contains(&self, id: i32) -> bool {
        let id = i64::from(id);
        self.0.range(..=id).next_back().is_some_and(|(_, high)| *high >= id)
    }

    pub fn contains_all(&self, range: &IdRange) -> bool {
        let (low, high) = (i64::from(*range.start()), i64::from(*range.end()));
        range.is_empty() || self.0.range(..=low).next_back().is_some_and(|(_, end)| *end >= high)
    }

    pub fn at_or_below(&self, id: i32) -> Option<i32> {
        let id = i64::from(id);
        self.0.range(..=id).next_back().map(|(_, high)| (*high).min(id) as i32)
    }

    pub fn at_or_above(&self, id: i32) -> Option<i32> {
        match self.contains(id) {
            true => Some(id),
            false => self.0.range(i64::from(id)..).next().map(|(low, _)| *low as i32),
        }
    }

    pub fn extend(&mut self, other: &Self) {
        other.iter().for_each(|range| self.insert(&range));
    }

    fn touching(&self, low: i64, high: i64) -> Vec<(i64, i64)> {
        self.0.range(..=high).rev().take_while(|(_, end)| **end >= low).map(|(start, end)| (*start, *end)).collect()
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    pub fn intersects(&self, range: &IdRange) -> bool {
        !range.is_empty() && self.at_or_below(*range.end()).is_some_and(|id| id >= *range.start())
    }

    pub fn insert(&mut self, range: &IdRange) {
        if range.is_empty() {
            return;
        }
        let (mut low, mut high) = (i64::from(*range.start()), i64::from(*range.end()));
        for (start, end) in self.touching(low - 1, high + 1) {
            self.0.remove(&start);
            low = low.min(start);
            high = high.max(end);
        }
        self.0.insert(low, high);
    }

    pub fn remove(&mut self, range: &IdRange) {
        let (low, high) = (i64::from(*range.start()), i64::from(*range.end()));
        for (start, end) in self.touching(low, high) {
            self.0.remove(&start);
            if start < low {
                self.0.insert(start, low - 1);
            }
            if end > high {
                self.0.insert(high + 1, end);
            }
        }
    }

    pub fn iter(&self) -> impl DoubleEndedIterator<Item = IdRange> + '_ {
        self.0.iter().map(|(low, high)| *low as i32..=*high as i32)
    }
}

impl From<IdRange> for IdRanges {
    fn from(range: IdRange) -> Self {
        let mut ranges = Self::default();
        ranges.insert(&range);
        ranges
    }
}

pub fn overlaps(first: &IdRange, second: &IdRange) -> bool {
    first.start() <= second.end() && second.start() <= first.end()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn list(ranges: &IdRanges) -> Vec<IdRange> {
        ranges.iter().collect()
    }

    #[test]
    fn neighbours_join_and_a_removal_splits() {
        let mut ranges = IdRanges::from(1..=5);
        ranges.insert(&(6..=9));
        ranges.insert(&(20..=30));
        assert_eq!(list(&ranges), [1..=9, 20..=30]);
        ranges.remove(&(4..=24));
        assert_eq!(list(&ranges), [1..=3, 25..=30]);
        ranges.insert(&(2..=i32::MAX));
        assert_eq!(list(&ranges), vec![1..=i32::MAX]);
        assert!(ranges.contains(i32::MAX) && !ranges.contains(0));
    }

    #[test]
    fn a_removal_inside_keeps_both_ends() {
        let mut ranges = IdRanges::from(1..=100);
        ranges.remove(&(10..=20));
        assert_eq!(list(&ranges), [1..=9, 21..=100]);
        assert_eq!((ranges.at_or_below(15), ranges.at_or_above(15)), (Some(9), Some(21)));
        assert!(ranges.intersects(&(9..=12)) && !ranges.intersects(&(10..=20)));
        assert!(ranges.contains_all(&(21..=30)) && !ranges.contains_all(&(9..=21)));
    }
}

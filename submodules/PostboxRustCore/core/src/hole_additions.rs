use crate::id_ranges::overlaps;
use crate::ids::{IdRange, PeerId};

const LIMIT: usize = 1024;

struct Addition {
    history: Option<(PeerId, i32)>,
    range: IdRange,
}

#[derive(Default)]
pub struct HoleAdditions {
    count: u64,
    latest: Vec<Addition>,
}

impl HoleAdditions {
    pub fn count(&self) -> u64 {
        self.count
    }

    pub fn record(&mut self, history: Option<(PeerId, i32)>, range: IdRange) {
        self.count += 1;
        self.latest.push(Addition { history, range });
        if self.latest.len() > LIMIT {
            self.latest.drain(..self.latest.len() - LIMIT / 2);
        }
    }

    pub fn has_added(&self, history: (PeerId, i32), range: &IdRange, since: u64) -> bool {
        let added = self.count.saturating_sub(since) as usize;
        added > self.latest.len()
            || self.latest[self.latest.len() - added..].iter().any(|addition| {
                addition.history.is_none_or(|other| other == history) && overlaps(&addition.range, range)
            })
    }
}

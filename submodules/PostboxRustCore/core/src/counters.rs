use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::buffer::{Reader, Writer};
use crate::id_ranges::IdRanges;
use crate::ids::{IdRange, PeerId};
use crate::key::{Key, KeyBytes};
use crate::postbox::{Changes, Tables};
use crate::value_box::{TableSpec, ValueBox};
use crate::view::assign;

pub const MENTION: i32 = 1;
pub const REACTION: i32 = 2;
pub const POLL_VOTE: i32 = 4;
pub const KINDS: [i32; 3] = [MENTION, REACTION, POLL_VOTE];

const PREFIX_LENGTH: usize = 21;

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct CounterKey {
    pub peer: PeerId,
    pub thread: Option<i64>,
    pub kind: i32,
}

impl CounterKey {
    pub fn of_chat(peer: PeerId, kind: i32) -> Self {
        Self { peer, thread: None, kind }
    }

    fn prefix(&self) -> Key {
        let thread = Key::from_i64(self.peer.to_i64()).with_i64(self.thread.unwrap_or(0));
        thread.with_u8(u8::from(self.thread.is_some())).with_i32(self.kind)
    }

    fn at(&self, id: i32) -> Key {
        self.prefix().with_i32(id)
    }

    fn read(key: &[u8]) -> Self {
        let thread = (key[16] != 0).then(|| key.i64_at(8));
        Self { peer: PeerId::from_i64(key.i64_at(0)), thread, kind: key.i32_at(17) }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CounterStats {
    pub count: i32,
    pub known_members: i32,
    pub lowest: Option<i32>,
    pub is_confirmed: bool,
}

impl CounterStats {
    fn add_member(&mut self, id: i32) {
        self.known_members += 1;
        self.lowest = Some(self.lowest.map_or(id, |lowest| lowest.min(id)));
    }

    fn has_unknown_members(&self) -> bool {
        self.count > self.known_members
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Known {
    Member,
    NonMember,
    Unknown,
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum WriteKind {
    Membership,
    Confirmation,
    ResetEnd,
}

#[derive(Default)]
pub struct CounterChanges {
    pub stats: BTreeMap<CounterKey, CounterStats>,
    answers: BTreeMap<CounterKey, BTreeSet<i32>>,
    resets: BTreeMap<CounterKey, BTreeSet<i32>>,
    marks: BTreeMap<CounterKey, i64>,
    writes_ahead: BTreeMap<CounterKey, i32>,
}

fn lists(ids: &BTreeMap<CounterKey, BTreeSet<i32>>, key: &CounterKey, id: i32) -> bool {
    ids.get(key).is_some_and(|ids| ids.contains(&id))
}

fn read_row(value: &[u8]) -> Option<(CounterStats, i32)> {
    let input = &mut Reader::new(value);
    let stats = CounterStats {
        count: input.i32()?,
        known_members: input.i32()?,
        lowest: Some(input.i32()?).filter(|lowest| *lowest != 0),
        is_confirmed: input.i8()? != 0,
    };
    Some((stats, input.i32()?))
}

pub struct CounterTables {
    value_box: Rc<ValueBox>,
    stats: TableSpec,
    ids: TableSpec,
    holes: TableSpec,
    mark: Cell<i64>,
    marks: RefCell<BTreeMap<CounterKey, i64>>,
    clears: RefCell<BTreeMap<CounterKey, (f64, Option<i32>)>>,
    writes_ahead: RefCell<BTreeMap<CounterKey, (i32, Option<i32>)>>,
}

impl CounterTables {
    pub fn new(value_box: Rc<ValueBox>, stats: i32, ids: i32, holes: i32) -> Self {
        Self {
            value_box,
            stats: TableSpec::compact(stats),
            ids: TableSpec::compact(ids),
            holes: TableSpec::compact(holes),
            mark: Cell::default(),
            marks: RefCell::default(),
            clears: RefCell::default(),
            writes_ahead: RefCell::default(),
        }
    }

    fn row(&self, key: &CounterKey) -> Option<(CounterStats, i32)> {
        read_row(&self.value_box.get(self.stats, &key.prefix())?)
    }

    pub fn stats(&self, key: &CounterKey) -> Option<CounterStats> {
        self.row(key).map(|(stats, _)| stats)
    }

    pub fn stats_of_kinds(&self, peer: PeerId, thread: Option<i64>, kinds: i32) -> BTreeMap<i32, CounterStats> {
        let kinds = KINDS.into_iter().filter(|kind| kinds & kind != 0);
        kinds.filter_map(|kind| Some((kind, self.stats(&CounterKey { peer, thread, kind })?))).collect()
    }

    pub fn stats_of_threads(&self, peer: PeerId, kinds: i32) -> BTreeMap<i64, BTreeMap<i32, CounterStats>> {
        let start = Key::from_i64(peer.to_i64());
        let mut threads = BTreeMap::<_, BTreeMap<_, _>>::new();
        self.value_box.range(self.stats, &start, &start.successor(), 0, |key, value| {
            let CounterKey { thread, kind, .. } = CounterKey::read(key);
            if let Some((thread, (stats, _))) = thread.filter(|_| kinds & kind != 0).zip(read_row(value)) {
                threads.entry(thread).or_default().insert(kind, stats);
            }
            true
        });
        threads
    }

    pub fn version(&self, key: &CounterKey) -> Option<i32> {
        self.row(key).map(|(_, version)| version)
    }

    pub fn keys(&self, peer: PeerId) -> Vec<CounterKey> {
        let start = Key::from_i64(peer.to_i64());
        let mut keys = Vec::new();
        self.value_box.range_keys(self.stats, &start, &start.successor(), 0, |key| {
            keys.push(CounterKey::read(key));
            true
        });
        keys
    }

    pub fn all_keys(&self) -> Vec<CounterKey> {
        let mut keys = Vec::new();
        self.value_box.scan_keys(self.stats, |key| {
            keys.push(CounterKey::read(key));
            true
        });
        keys
    }

    pub fn holes(&self, key: &CounterKey) -> IdRanges {
        let start = key.prefix();
        let mut holes = IdRanges::default();
        self.value_box.range(self.holes, &start, &start.successor(), 0, |key, value| {
            let last = Reader::new(value).i32().unwrap_or(0);
            holes.insert(&(key.i32_at(PREFIX_LENGTH)..=last));
            true
        });
        holes
    }

    fn set_holes(&self, key: &CounterKey, holes: &IdRanges) {
        let start = key.prefix();
        self.value_box.remove_range(self.holes, &start, &start.successor());
        for hole in holes.iter() {
            self.value_box.set(self.holes, &key.at(*hole.start()), &hole.end().to_le_bytes());
        }
    }

    fn close_holes(&self, key: &CounterKey, range: &IdRange) -> bool {
        let mut holes = self.holes(key);
        let is_changed = holes.intersects(range);
        if is_changed {
            holes.remove(range);
            self.set_holes(key, &holes);
        }
        is_changed
    }

    fn recorded(&self, key: &CounterKey, id: i32) -> Option<bool> {
        self.value_box.get(self.ids, &key.at(id))?.first().map(|value| *value == 1)
    }

    pub fn has_recorded(&self, key: &CounterKey, id: i32) -> bool {
        self.recorded(key, id).is_some()
    }

    fn record(&self, key: &CounterKey, id: i32, is_member: bool) {
        self.value_box.set(self.ids, &key.at(id), &[u8::from(is_member)]);
    }

    fn forget(&self, key: &CounterKey, id: i32) {
        self.value_box.remove(self.ids, &key.at(id), false);
    }

    fn each_recorded(&self, key: &CounterKey, range: &IdRange, mut each: impl FnMut(i32, bool) -> bool) {
        if range.is_empty() || *range.end() < 1 {
            return;
        }
        let start = if *range.start() <= 0 { key.prefix() } else { key.at(*range.start()).predecessor() };
        let end = if *range.end() == i32::MAX { key.prefix().successor() } else { key.at(*range.end()).successor() };
        self.value_box
            .range(self.ids, &start, &end, 0, |key, value| each(key.i32_at(PREFIX_LENGTH), value.first() == Some(&1)));
    }

    fn members_in(&self, key: &CounterKey, range: &IdRange, limit: usize) -> Vec<i32> {
        let mut members = Vec::new();
        self.each_recorded(key, range, |id, is_member| {
            if is_member {
                members.push(id);
            }
            limit == 0 || members.len() < limit
        });
        members
    }

    pub fn members(&self, key: &CounterKey, first: i32, limit: usize) -> Vec<i32> {
        self.members_in(key, &(first..=i32::MAX), limit)
    }

    fn lowest_from(&self, key: &CounterKey, id: i32) -> Option<i32> {
        self.members(key, id, 1).first().copied()
    }

    fn known(&self, key: &CounterKey, id: i32) -> Known {
        match self.recorded(key, id) {
            Some(true) => Known::Member,
            None if self.holes(key).contains(id) => Known::Unknown,
            _ => Known::NonMember,
        }
    }

    fn remove_member(&self, key: &CounterKey, id: i32, stats: &mut CounterStats) {
        stats.known_members -= 1;
        if stats.lowest == Some(id) {
            stats.lowest = self.lowest_from(key, id);
        }
    }

    fn forget_range(&self, key: &CounterKey, range: &IdRange, forgets_members: bool) -> i32 {
        let mut ids = Vec::new();
        self.each_recorded(key, range, |id, is_member| {
            if forgets_members || !is_member {
                ids.push((id, is_member));
            }
            true
        });
        ids.iter().for_each(|(id, _)| self.forget(key, *id));
        ids.iter().filter(|(_, is_member)| *is_member).count() as i32
    }

    fn write(&self, key: &CounterKey, mut stats: CounterStats, kind: WriteKind, changes: &mut CounterChanges) {
        let previous = self.row(key);
        let mut moves_membership = kind == WriteKind::Membership;
        stats.count = stats.count.max(stats.known_members);
        if self.holes(key).is_empty() {
            stats.count = stats.known_members;
        } else {
            let counts_nothing_unknown =
                stats.count == 0 || (kind == WriteKind::ResetEnd && !stats.has_unknown_members());
            if stats.is_confirmed && counts_nothing_unknown && !changes.resets.contains_key(key) {
                self.set_holes(key, &IdRanges::default());
                self.forget_range(key, &(i32::MIN..=i32::MAX), false);
                moves_membership = true;
            }
        }
        let mut version = previous.map_or(0, |(_, version)| version);
        if moves_membership {
            version = version.wrapping_add(1);
            self.mark.set(self.mark.get() + 1);
            changes.marks.insert(*key, self.mark.get());
        }
        if previous == Some((stats, version)) {
            return;
        }
        let mut value = Writer::default();
        value.i32(stats.count).i32(stats.known_members).i32(stats.lowest.unwrap_or(0));
        value.i8(i8::from(stats.is_confirmed)).i32(version);
        self.value_box.set(self.stats, &key.prefix(), &value.take());
        if previous.map(|(stats, _)| stats) != Some(stats) {
            changes.stats.insert(*key, stats);
        }
    }

    pub fn reset(
        &self,
        key: &CounterKey,
        last_unknown: i32,
        count: i32,
        is_confirmed: bool,
        answer: &[i32],
        changes: &mut CounterChanges,
    ) {
        let start = key.prefix();
        self.value_box.remove_range(self.ids, &start, &start.successor());
        self.set_holes(key, &IdRanges::from(1..=last_unknown));
        changes.answers.insert(*key, answer.iter().copied().collect());
        changes.resets.insert(*key, answer.iter().copied().collect());
        let stats = CounterStats { count, known_members: 0, lowest: None, is_confirmed };
        self.write(key, stats, WriteKind::Membership, changes);
    }

    pub fn touch(&self, key: &CounterKey, changes: &mut CounterChanges) {
        if let Some(stats) = self.stats(key) {
            self.write(key, stats, WriteKind::Membership, changes);
        }
    }

    pub fn set_confirmed(&self, key: &CounterKey, is_confirmed: bool, changes: &mut CounterChanges) {
        if let Some(stats) = self.stats(key) {
            self.write(key, CounterStats { is_confirmed, ..stats }, WriteKind::Confirmation, changes);
        }
    }

    pub fn unconfirm_all(&self, except: &BTreeSet<CounterKey>, changes: &mut CounterChanges) {
        for key in self.all_keys().iter().filter(|key| !except.contains(key)) {
            if self.stats(key).is_some_and(|stats| stats.is_confirmed) {
                self.set_confirmed(key, false, changes);
            }
        }
    }

    pub fn unconfirm_unknown(&self, key: &CounterKey, changes: &mut CounterChanges) {
        if self.stats(key).is_some_and(|stats| stats.has_unknown_members()) && !self.holes(key).is_empty() {
            self.set_confirmed(key, false, changes);
        }
    }

    pub fn set_member(
        &self,
        key: &CounterKey,
        id: i32,
        is_member: bool,
        was_member: bool,
        changes: &mut CounterChanges,
    ) {
        let Some(mut stats) = self.stats(key) else { return };
        let is_reset_answer = lists(&changes.resets, key, id);
        let is_unexpected = !lists(&changes.answers, key, id);
        match (self.known(key, id), is_member) {
            (Known::Member, true) | (Known::NonMember, false) => return,
            (Known::NonMember, true) if was_member && !is_reset_answer => return,
            (Known::Member, false) if is_reset_answer => {
                self.record(key, id, false);
                self.remove_member(key, id, &mut stats);
            }
            (Known::Member, false) => {
                self.forget(key, id);
                stats.count -= 1;
                self.remove_member(key, id, &mut stats);
            }
            (Known::Unknown, false) => {
                self.record(key, id, false);
                stats.is_confirmed &= !(stats.has_unknown_members() && is_unexpected);
            }
            (known, true) => {
                self.record(key, id, true);
                stats.count += i32::from(known == Known::NonMember && !is_reset_answer);
                stats.add_member(id);
                stats.is_confirmed &= !(known == Known::Unknown && is_unexpected);
            }
        }
        self.write(key, stats, WriteKind::Membership, changes);
    }

    pub fn delete(&self, key: &CounterKey, id: i32, changes: &mut CounterChanges) {
        let Some(mut stats) = self.stats(key) else { return };
        match self.recorded(key, id) {
            Some(true) => {
                self.forget(key, id);
                stats.count -= 1;
                self.remove_member(key, id, &mut stats);
            }
            Some(false) => return self.forget(key, id),
            None if self.holes(key).contains(id) => stats.is_confirmed &= !stats.has_unknown_members(),
            None => return,
        }
        self.write(key, stats, WriteKind::Membership, changes);
    }

    pub fn remove_range(&self, key: &CounterKey, range: &IdRange, changes: &mut CounterChanges) {
        let Some(mut stats) = self.stats(key).filter(|_| !range.is_empty()) else { return };
        let removed = self.forget_range(key, range, true);
        stats.count -= removed;
        stats.known_members -= removed;
        stats.is_confirmed &= !(self.close_holes(key, range) && stats.has_unknown_members());
        stats.lowest = self.lowest_from(key, i32::MIN);
        self.write(key, stats, WriteKind::Membership, changes);
    }

    pub fn fill(
        &self,
        key: &CounterKey,
        range: &IdRange,
        members: &[i32],
        server_count: Option<i32>,
        changes: &mut CounterChanges,
    ) {
        if self.stats(key).is_none() {
            return;
        }
        let members: BTreeSet<i32> = members.iter().copied().filter(|id| range.contains(id)).collect();
        changes.answers.entry(*key).or_default().extend(&members);
        for id in self.members_in(key, range, 0).into_iter().filter(|id| !members.contains(id)) {
            self.set_member(key, id, false, false, changes);
        }
        members.iter().for_each(|id| self.set_member(key, *id, true, false, changes));
        let Some(mut stats) = self.stats(key) else { return };
        self.close_holes(key, range);
        self.forget_range(key, range, false);
        if let Some(count) = server_count {
            let is_complete = self.holes(key).is_empty();
            stats.is_confirmed = if is_complete { count == stats.known_members } else { count >= stats.known_members };
            if stats.is_confirmed {
                stats.count = count;
            }
        }
        self.write(key, stats, WriteKind::Membership, changes);
    }

    pub fn mark(&self) -> i64 {
        self.mark.get()
    }

    pub fn is_changed_since(&self, key: &CounterKey, mark: i64) -> bool {
        self.marks.borrow().get(key).is_some_and(|change| *change > mark)
    }

    pub fn note_clear(&self, key: CounterKey, time: f64) {
        self.clears.borrow_mut().insert(key, (time, self.version(&key)));
    }

    pub fn take_moved_after_clear(&self, since: f64) -> Vec<CounterKey> {
        let mut moved = Vec::new();
        self.clears.borrow_mut().retain(|key, (time, version)| {
            let is_moved = *time >= since && self.version(key) != *version;
            if is_moved {
                moved.push(*key);
            }
            *time >= since && !is_moved
        });
        moved
    }

    pub fn note_write_ahead(&self, key: CounterKey, position: i32, changes: &mut CounterChanges) {
        changes.writes_ahead.insert(key, position);
    }

    pub fn drop_write_ahead(&self, key: &CounterKey, changes: &mut CounterChanges) {
        changes.writes_ahead.remove(key);
        self.writes_ahead.borrow_mut().remove(key);
    }

    pub fn take_moved_before_catching_up(&self, is_caught_up: impl Fn(&CounterKey, i32) -> bool) -> Vec<CounterKey> {
        let mut moved = Vec::new();
        self.writes_ahead.borrow_mut().retain(|key, (position, version)| {
            let is_moved = self.version(key) != *version;
            if is_moved {
                moved.push(*key);
            }
            !is_moved && !is_caught_up(key, *position)
        });
        moved
    }

    pub(crate) fn commit(&self, changes: &mut CounterChanges) {
        for key in std::mem::take(&mut changes.resets).keys() {
            let stats = self.stats(key).filter(|stats| stats.is_confirmed && !stats.has_unknown_members());
            if let Some(stats) = stats.filter(|_| !self.holes(key).is_empty()) {
                self.write(key, stats, WriteKind::ResetEnd, changes);
            }
        }
        for (key, position) in std::mem::take(&mut changes.writes_ahead) {
            self.writes_ahead.borrow_mut().insert(key, (position, self.version(&key)));
        }
        self.marks.borrow_mut().append(&mut changes.marks);
    }
}

pub struct CounterStatsView {
    keys: BTreeSet<CounterKey>,
    stats: BTreeMap<CounterKey, CounterStats>,
}

impl CounterStatsView {
    pub fn new(tables: &Tables, keys: BTreeSet<CounterKey>) -> Self {
        let mut view = Self { keys, stats: BTreeMap::new() };
        view.refresh(tables);
        view
    }

    pub fn stats(&self) -> &BTreeMap<CounterKey, CounterStats> {
        &self.stats
    }

    pub fn refresh(&mut self, tables: &Tables) -> bool {
        let counters = &tables.history.counters;
        let stats = self.keys.iter().filter_map(|key| Some((*key, counters.stats(key)?))).collect();
        assign(&mut self.stats, stats)
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        changes.messages.counters.stats.keys().any(|key| self.keys.contains(key)) && self.refresh(tables)
    }
}

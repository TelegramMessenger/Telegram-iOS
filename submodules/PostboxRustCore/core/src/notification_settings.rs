use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::rc::Rc;

use crate::buffer::Reader;
use crate::host::{Host, Object};
use crate::ids::PeerId;
use crate::key::{Key, KeyBytes};
use crate::peers::peer_key;
use crate::value_box::{TableSpec, ValueBox};

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct NotificationEntry {
    pub current: Option<Object>,
    pub pending: Option<Object>,
}

impl NotificationEntry {
    fn read(value: &[u8]) -> Self {
        let mut reader = Reader::new(value);
        let flags = reader.i32().unwrap_or(0);
        let mut object = |flag: i32| {
            if flags & flag == 0 {
                return None;
            }
            let length = usize::try_from(reader.i32()?).ok()?;
            reader.take(length).map(<[u8]>::to_vec)
        };
        Self { current: object(1), pending: object(2) }
    }

    fn write(&self) -> Vec<u8> {
        let flags = i32::from(self.current.is_some()) | i32::from(self.pending.is_some()) << 1;
        let mut value = flags.to_le_bytes().to_vec();
        for object in [&self.current, &self.pending].into_iter().flatten() {
            value.extend_from_slice(&(object.len() as i32).to_le_bytes());
            value.extend_from_slice(object);
        }
        value
    }

    pub fn effective(&self) -> Option<&Object> {
        self.pending.as_ref().or(self.current.as_ref())
    }
}

#[derive(Default)]
pub struct NotificationChanges {
    pub settings: BTreeMap<PeerId, (Option<Object>, Object)>,
    pub pending: BTreeSet<PeerId>,
    pub timestamps: BTreeMap<PeerId, Option<i32>>,
}

impl NotificationChanges {
    pub fn is_empty(&self) -> bool {
        self.settings.is_empty() && self.pending.is_empty() && self.timestamps.is_empty()
    }
}

pub struct NotificationTableIds {
    pub settings: i32,
    pub pending: i32,
    pub timestamps: i32,
    pub schedule: i32,
}

pub struct NotificationTables {
    value_box: Rc<ValueBox>,
    host: Rc<dyn Host>,
    settings: TableSpec,
    pending: TableSpec,
    timestamps: TableSpec,
    schedule: TableSpec,
    cached: RefCell<HashMap<PeerId, NotificationEntry>>,
    previous: RefCell<BTreeMap<PeerId, NotificationEntry>>,
}

fn schedule_key(timestamp: i32, peer: PeerId) -> Key {
    Key::new().with_i32(timestamp).with_i64(peer.to_i64())
}

impl NotificationTables {
    pub fn new(value_box: &Rc<ValueBox>, host: Rc<dyn Host>, ids: NotificationTableIds) -> Self {
        Self {
            value_box: value_box.clone(),
            host,
            settings: TableSpec::compact_int64(ids.settings),
            pending: TableSpec::int64(ids.pending),
            timestamps: TableSpec::compact_int64(ids.timestamps),
            schedule: TableSpec::compact(ids.schedule),
            cached: RefCell::default(),
            previous: RefCell::default(),
        }
    }

    pub fn get(&self, peer: PeerId) -> NotificationEntry {
        let load = || {
            let value = self.value_box.get(self.settings, &peer_key(peer));
            value.map(|value| NotificationEntry::read(&value)).unwrap_or_default()
        };
        self.cached.borrow_mut().entry(peer).or_insert_with(load).clone()
    }

    pub fn effective(&self, peer: PeerId) -> Option<Object> {
        self.get(peer).effective().cloned()
    }

    fn put(&self, peer: PeerId, previous: NotificationEntry, entry: NotificationEntry) {
        self.previous.borrow_mut().entry(peer).or_insert(previous);
        self.cached.borrow_mut().insert(peer, entry);
    }

    fn note(&self, peer: PeerId, previous: &NotificationEntry, changes: &mut NotificationChanges) {
        if let Some(updated) = self.effective(peer) {
            let previous = previous.effective().cloned();
            changes.settings.entry(peer).or_insert_with(|| (previous, Vec::new())).1 = updated;
        }
    }

    fn change_current(&self, peer: PeerId, settings: Object, changes: &mut NotificationChanges) {
        let previous = self.get(peer);
        if previous.current.as_ref() == Some(&settings) {
            return;
        }
        self.set_timestamp(peer, self.host.notification_reset_timestamp(&settings), changes);
        let entry = NotificationEntry { current: Some(settings), pending: previous.pending.clone() };
        self.put(peer, previous, entry);
    }

    fn change_pending(&self, peer: PeerId, settings: Option<Object>, changes: &mut NotificationChanges) {
        let previous = self.get(peer);
        if previous.pending == settings {
            return;
        }
        changes.pending.insert(peer);
        if settings.is_some() {
            self.value_box.set(self.pending, &peer_key(peer), &[]);
        } else {
            self.value_box.remove(self.pending, &peer_key(peer), false);
        }
        let entry = NotificationEntry { current: previous.current.clone(), pending: settings };
        self.put(peer, previous, entry);
    }

    pub fn set_current(&self, peer: PeerId, settings: Object, changes: &mut NotificationChanges) {
        let previous = self.get(peer);
        self.change_current(peer, settings, changes);
        if self.get(peer) != previous {
            self.note(peer, &previous, changes);
        }
    }

    pub fn set_pending(&self, peer: PeerId, settings: Option<Object>, changes: &mut NotificationChanges) {
        let previous = self.get(peer);
        self.change_pending(peer, settings, changes);
        if self.get(peer) != previous {
            self.note(peer, &previous, changes);
        }
    }

    pub fn reset_all(&self, settings: &Object, changes: &mut NotificationChanges) {
        let mut peers = Vec::new();
        let (start, end) = (Key::from_i64(0), Key::from_i64(i64::MAX));
        self.value_box.range_keys(self.settings, &start, &end, 0, |key| {
            peers.push(PeerId::from_i64(key.i64_at(0)));
            true
        });
        for peer in peers {
            let previous = self.get(peer);
            let Some(current) = &previous.current else { continue };
            if current == settings && previous.pending.is_none() {
                continue;
            }
            self.change_current(peer, settings.clone(), changes);
            self.change_pending(peer, None, changes);
            changes.settings.insert(peer, (previous.effective().cloned(), settings.clone()));
        }
    }

    pub fn all(&self) -> BTreeMap<PeerId, Object> {
        let mut settings = BTreeMap::new();
        self.value_box.scan(self.settings, |key, value| {
            let peer = PeerId::from_i64(key.i64_at(0));
            let cached = self.cached.borrow().get(&peer).cloned();
            let entry = cached.unwrap_or_else(|| NotificationEntry::read(value));
            if let Some(effective) = entry.effective() {
                settings.insert(peer, effective.clone());
            }
            true
        });
        settings
    }

    pub fn pending_peers(&self) -> Vec<PeerId> {
        let mut peers = Vec::new();
        self.value_box.scan_keys(self.pending, |key| {
            peers.push(PeerId::from_i64(key.i64_at(0)));
            true
        });
        peers
    }

    pub fn updated(&self) -> BTreeMap<PeerId, NotificationEntry> {
        self.previous.borrow().clone()
    }

    fn set_timestamp(&self, peer: PeerId, timestamp: Option<i32>, changes: &mut NotificationChanges) {
        let value = self.value_box.get(self.timestamps, &peer_key(peer));
        let previous = value.and_then(|value| Reader::new(&value).i32());
        if previous == timestamp {
            return;
        }
        if let Some(previous) = previous {
            self.value_box.remove(self.schedule, &schedule_key(previous, peer), false);
        }
        match timestamp {
            Some(timestamp) => {
                self.value_box.set(self.schedule, &schedule_key(timestamp, peer), &[]);
                self.value_box.set(self.timestamps, &peer_key(peer), &timestamp.to_le_bytes());
            }
            None => self.value_box.remove(self.timestamps, &peer_key(peer), false),
        }
        changes.timestamps.insert(peer, timestamp);
    }

    pub fn earliest_timestamp(&self) -> Option<i32> {
        let mut earliest = None;
        let (start, end) = (Key::new().with_i32(0), Key::from(vec![0xff; 12]));
        self.value_box.range_keys(self.schedule, &start, &end, 1, |key| {
            earliest = Some(key.i32_at(0));
            false
        });
        earliest
    }

    pub fn due(&self, timestamp: i32) -> Vec<(PeerId, Object)> {
        let mut peers = Vec::new();
        let end = schedule_key(timestamp.wrapping_add(1), PeerId::from_i64(0));
        self.value_box.range_keys(self.schedule, &Key::new().with_i32(0), &end, 0, |key| {
            peers.push(PeerId::from_i64(key.i64_at(4)));
            true
        });
        peers.into_iter().filter_map(|peer| Some((peer, self.get(peer).current?))).collect()
    }

    pub fn clear_memory_cache(&self) {
        self.cached.take();
        self.previous.take();
    }

    pub fn before_commit(&self) {
        for peer in self.previous.take().into_keys() {
            self.value_box.set(self.settings, &peer_key(peer), &self.get(peer).write());
        }
    }
}

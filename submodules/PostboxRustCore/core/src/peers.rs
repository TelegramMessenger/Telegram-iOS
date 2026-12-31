use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::rc::Rc;

use crate::buffer::Reader;
use crate::host::{Host, Object, Peer};
use crate::ids::PeerId;
use crate::key::{Key, KeyBytes};
use crate::notification_settings::{NotificationChanges, NotificationTableIds, NotificationTables};
use crate::peer_names::{NameCategories, PeerNameTables};
use crate::value_box::{TableSpec, ValueBox};

const CACHED_OBJECTS: usize = 4096;

pub(crate) fn peer_key(peer: PeerId) -> Key {
    Key::from_i64(peer.to_i64())
}

pub struct PeerObjectTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    cached: RefCell<HashMap<PeerId, Option<Object>>>,
    previous: RefCell<BTreeMap<PeerId, Option<Object>>>,
}

impl PeerObjectTable {
    fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::int64(id), cached: RefCell::default(), previous: RefCell::default() }
    }

    pub fn get(&self, peer: PeerId) -> Option<Object> {
        if let Some(object) = self.cached.borrow().get(&peer) {
            return object.clone();
        }
        let object = self.value_box.get(self.spec, &peer_key(peer));
        self.cached.borrow_mut().insert(peer, object.clone());
        object
    }

    fn set(&self, peer: PeerId, object: Object) {
        let previous = self.get(peer);
        self.previous.borrow_mut().entry(peer).or_insert(previous);
        self.cached.borrow_mut().insert(peer, Some(object));
    }

    pub fn updated(&self) -> BTreeMap<PeerId, Option<Object>> {
        self.previous.borrow().clone()
    }

    fn clear_memory_cache(&self) {
        self.cached.borrow_mut().clear();
    }

    fn before_commit(&self) {
        let updated = self.previous.take();
        let mut cached = self.cached.borrow_mut();
        for peer in updated.keys() {
            if let Some(Some(object)) = cached.get(peer) {
                self.value_box.set(self.spec, &peer_key(*peer), object);
            }
        }
        if cached.len() > CACHED_OBJECTS {
            cached.clear();
        }
    }
}

struct AssociationTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    cached: RefCell<HashMap<PeerId, BTreeSet<PeerId>>>,
    updated: RefCell<BTreeSet<PeerId>>,
}

impl AssociationTable {
    fn get(&self, target: PeerId) -> BTreeSet<PeerId> {
        let load = || {
            let value = self.value_box.get(self.spec, &peer_key(target)).unwrap_or_default();
            let mut reader = Reader::new(&value);
            std::iter::from_fn(|| reader.i64()).map(PeerId::from_i64).collect()
        };
        self.cached.borrow_mut().entry(target).or_insert_with(load).clone()
    }

    fn change(&self, target: PeerId, source: PeerId, is_associated: bool) {
        let mut sources = self.get(target);
        let is_changed = if is_associated { sources.insert(source) } else { sources.remove(&source) };
        if is_changed {
            self.cached.borrow_mut().insert(target, sources);
            self.updated.borrow_mut().insert(target);
        }
    }

    fn before_commit(&self) {
        for target in self.updated.take() {
            let sources = self.get(target);
            if sources.is_empty() {
                self.value_box.remove(self.spec, &peer_key(target), false);
            } else {
                let value: Vec<u8> = sources.iter().flat_map(|source| source.to_i64().to_le_bytes()).collect();
                self.value_box.set(self.spec, &peer_key(target), &value);
            }
        }
    }
}

struct TimeoutTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    updated: RefCell<BTreeMap<(u32, PeerId), bool>>,
}

impl TimeoutTable {
    fn key(timestamp: u32, peer: PeerId) -> Key {
        Key::new().with_u32(timestamp).with_i64(peer.to_i64())
    }

    fn earliest(&self) -> Option<(PeerId, u32)> {
        let mut result = None;
        let (start, end) = (Key::from(vec![0; 12]), Key::from(vec![0xff; 12]));
        self.value_box.range_keys(self.spec, &start, &end, 1, |key| {
            result = Some((PeerId::from_i64(key.i64_at(4)), key.u32_at(0)));
            false
        });
        result
    }

    fn set(&self, peer: PeerId, timestamp: u32, is_present: bool) {
        let mut updated = self.updated.borrow_mut();
        let current = updated.get(&(timestamp, peer)).copied();
        let was_present = current.unwrap_or_else(|| self.value_box.exists(self.spec, &Self::key(timestamp, peer)));
        if was_present != is_present {
            updated.insert((timestamp, peer), is_present);
        }
    }

    fn before_commit(&self) {
        for ((timestamp, peer), is_present) in self.updated.take() {
            let key = Self::key(timestamp, peer);
            if is_present {
                self.value_box.set(self.spec, &key, &[]);
            } else {
                self.value_box.remove(self.spec, &key, false);
            }
        }
    }
}

struct ContactTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    peers: RefCell<Option<BTreeSet<PeerId>>>,
    previous: RefCell<Option<BTreeSet<PeerId>>>,
}

impl ContactTable {
    fn with<T>(&self, body: impl FnOnce(&BTreeSet<PeerId>) -> T) -> T {
        let mut peers = self.peers.borrow_mut();
        body(peers.get_or_insert_with(|| {
            let mut peers = BTreeSet::new();
            self.value_box.scan_keys(self.spec, |key| {
                peers.insert(PeerId::from_i64(key.i64_at(0)));
                true
            });
            peers
        }))
    }

    fn replace(&self, peers: BTreeSet<PeerId>) {
        let current = self.with(BTreeSet::clone);
        self.previous.borrow_mut().get_or_insert(current);
        *self.peers.borrow_mut() = Some(peers);
    }

    fn updated(&self) -> BTreeMap<PeerId, bool> {
        let previous = self.previous.borrow();
        let Some(previous) = previous.as_ref() else { return BTreeMap::new() };
        self.with(|peers| peers.symmetric_difference(previous).map(|peer| (*peer, peers.contains(peer))).collect())
    }

    fn before_commit(&self, names: &PeerNameTables) {
        for (peer, is_contact) in self.updated() {
            if is_contact {
                self.value_box.set(self.spec, &peer_key(peer), &[]);
            } else {
                self.value_box.remove(self.spec, &peer_key(peer), false);
            }
            names.set_category(peer, NameCategories::CONTACTS, is_contact);
        }
        self.previous.take();
    }
}

#[derive(Default)]
pub struct PeerChanges {
    pub peers: BTreeMap<PeerId, Object>,
    pub cached_data: BTreeMap<PeerId, (Option<Object>, Object)>,
    pub presences: BTreeMap<PeerId, Object>,
    pub contacts: Option<BTreeSet<PeerId>>,
    pub remote_contact_count: Option<i32>,
    pub notifications: NotificationChanges,
    pub timeouts: bool,
}

impl PeerChanges {
    pub fn is_empty(&self) -> bool {
        self.peers.is_empty()
            && self.cached_data.is_empty()
            && self.presences.is_empty()
            && self.contacts.is_none()
            && self.remote_contact_count.is_none()
            && self.notifications.is_empty()
            && !self.timeouts
    }
}

pub struct PeerTableIds {
    pub peers: i32,
    pub contacts: i32,
    pub cached_data: i32,
    pub presences: i32,
    pub name_tokens: i32,
    pub names: i32,
    pub associations: i32,
    pub timeouts: i32,
    pub notifications: NotificationTableIds,
}

pub struct PeerTables {
    host: Rc<dyn Host>,
    pub peers: PeerObjectTable,
    pub cached_data: PeerObjectTable,
    pub presences: PeerObjectTable,
    pub names: PeerNameTables,
    pub notifications: NotificationTables,
    contacts: ContactTable,
    associations: AssociationTable,
    timeouts: TimeoutTable,
}

impl PeerTables {
    pub fn new(value_box: &Rc<ValueBox>, host: Rc<dyn Host>, ids: PeerTableIds) -> Self {
        let store = || value_box.clone();
        Self {
            peers: PeerObjectTable::new(store(), ids.peers),
            cached_data: PeerObjectTable::new(store(), ids.cached_data),
            presences: PeerObjectTable::new(store(), ids.presences),
            names: PeerNameTables::new(store(), ids.names, ids.name_tokens),
            notifications: NotificationTables::new(value_box, host.clone(), ids.notifications),
            contacts: ContactTable {
                value_box: store(),
                spec: TableSpec::compact(ids.contacts),
                peers: RefCell::default(),
                previous: RefCell::default(),
            },
            associations: AssociationTable {
                value_box: store(),
                spec: TableSpec::int64(ids.associations),
                cached: RefCell::default(),
                updated: RefCell::default(),
            },
            timeouts: TimeoutTable {
                value_box: store(),
                spec: TableSpec::binary(ids.timeouts),
                updated: RefCell::default(),
            },
            host,
        }
    }

    pub fn host(&self) -> &Rc<dyn Host> {
        &self.host
    }

    pub fn peer(&self, id: PeerId) -> Option<Peer> {
        self.peers.get(id).map(|peer| self.host.peer(&peer))
    }

    pub fn update_peer(
        &self,
        id: PeerId,
        update: impl FnOnce(Option<&[u8]>) -> Option<Object>,
        changes: &mut PeerChanges,
    ) {
        let current = self.peers.get(id);
        let Some(updated) = update(current.as_deref()) else { return };
        let peer = self.host.peer(&updated);
        self.peers.set(peer.id, updated.clone());
        changes.peers.insert(peer.id, updated);
        let previous = current.map(|current| self.host.peer(&current).name);
        let was_empty = previous.as_ref().is_none_or(|name| name.is_empty());
        if (was_empty && peer.name.is_empty()) || previous.as_ref() == Some(&peer.name) {
            return;
        }
        for associated in self.associated(id) {
            self.names.set_name(associated, peer.name.clone());
        }
        self.names.set_name(id, peer.name);
    }

    pub fn associated(&self, id: PeerId) -> BTreeSet<PeerId> {
        self.associations.get(id)
    }

    pub fn update_cached_data(
        &self,
        peer: PeerId,
        update: impl FnOnce(Option<&[u8]>) -> Option<Object>,
        changes: &mut PeerChanges,
    ) {
        let current = self.cached_data.get(peer);
        if let Some(updated) = update(current.as_deref()) {
            self.cached_data.set(peer, updated.clone());
            changes.cached_data.entry(peer).or_insert_with(|| (current, Vec::new())).1 = updated;
        }
    }

    pub fn set_presence(&self, peer: PeerId, presence: Object, changes: &mut PeerChanges) {
        if self.presences.get(peer).as_ref() != Some(&presence) {
            self.presences.set(peer, presence.clone());
            changes.presences.insert(peer, presence);
        }
    }

    pub fn contacts(&self) -> BTreeSet<PeerId> {
        self.contacts.with(BTreeSet::clone)
    }

    pub fn is_contact(&self, peer: PeerId) -> bool {
        self.contacts.with(|contacts| contacts.contains(&peer))
    }

    pub fn updated_contacts(&self) -> BTreeMap<PeerId, bool> {
        self.contacts.updated()
    }

    pub fn replace_contacts(&self, peers: BTreeSet<PeerId>, changes: &mut PeerChanges) {
        self.contacts.replace(peers.clone());
        changes.contacts = Some(peers);
    }

    pub fn search_contacts(&self, query: &str) -> Vec<(PeerId, Object)> {
        let mut found: Vec<(String, PeerId, Object)> = Vec::new();
        for id in self.names.matching(&*self.host, query) {
            if self.is_contact(id) {
                if let Some(peer) = self.peers.get(id) {
                    found.push((self.host.peer(&peer).name.last_name_first(), id, peer));
                }
            }
        }
        found.sort();
        found.into_iter().map(|(_, id, peer)| (id, peer)).collect()
    }

    pub fn earliest_timeout(&self) -> Option<(PeerId, u32)> {
        self.timeouts.earliest()
    }

    pub fn remove_timeout(&self, peer: PeerId, timestamp: u32) {
        self.timeouts.set(peer, timestamp, false);
    }

    pub(crate) fn update_timeouts(&self, changes: &mut PeerChanges) {
        for (id, previous) in self.peers.updated() {
            let previous = previous.and_then(|peer| self.host.peer(&peer).timeout);
            let current = self.peer(id).and_then(|peer| peer.timeout);
            if previous == current {
                continue;
            }
            for (timestamp, is_present) in [(previous, false), (current, true)] {
                if let Some(timestamp) = timestamp {
                    self.timeouts.set(id, timestamp, is_present);
                }
            }
        }
        changes.timeouts = !self.timeouts.updated.borrow().is_empty();
    }

    pub fn clear_memory_cache(&self) {
        self.peers.clear_memory_cache();
        self.cached_data.clear_memory_cache();
        self.presences.clear_memory_cache();
        self.notifications.clear_memory_cache();
        self.contacts.peers.take();
        self.associations.cached.take();
    }

    pub fn before_commit(&self) {
        for (id, previous) in self.peers.updated() {
            let previous = previous.and_then(|peer| self.host.peer(&peer).associated);
            let current = self.peer(id).and_then(|peer| peer.associated);
            if previous == current {
                continue;
            }
            if let Some(target) = previous {
                self.associations.change(target, id, false);
            }
            if let Some(target) = current {
                self.associations.change(target, id, true);
            }
        }
        self.peers.before_commit();
        self.contacts.before_commit(&self.names);
        self.notifications.before_commit();
        self.cached_data.before_commit();
        self.presences.before_commit();
        self.names.before_commit(self);
        self.associations.before_commit();
        self.timeouts.before_commit();
    }
}

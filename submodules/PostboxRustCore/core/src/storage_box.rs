use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::fs;
use std::thread;
use std::time::Duration;

use postbox_sqlite::{self as sqlite, crypto::md5};

use crate::buffer::Reader;
use crate::key::Key;
use crate::value_box::{OpenFailure, Options, TableSpec, ValueBox};

const INFO: TableSpec = TableSpec::compact(15);
const REFERENCES: TableSpec = TableSpec::compact(16);
const PEER_ITEMS: TableSpec = TableSpec::compact(17);
const PEER_SIZES: TableSpec = TableSpec::compact(19);
const SIZES: TableSpec = TableSpec::compact(20);
const METADATA: TableSpec = TableSpec::compact(21);
const METADATA_KEY: [u8; 2] = [0, 0];
const CURRENT_VERSION: &[u8] = br#"{"version":2}"#;

pub type ItemHash = [u8; 16];

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct MediaReference {
    pub peer: i64,
    pub message_namespace: u8,
    pub message: i32,
}

impl MediaReference {
    pub const NONE: Self = Self { peer: 0, message_namespace: 0, message: 0 };

    fn read(key: &[u8]) -> Self {
        Self {
            peer: number(key, 16),
            message_namespace: key[24],
            message: i32::from_be_bytes(std::array::from_fn(|index| key[25 + index])),
        }
    }
}

pub type ItemReferences = (Vec<u8>, Vec<MediaReference>);

#[derive(Debug, Clone)]
pub struct StoredItem {
    pub reference: MediaReference,
    pub id: Vec<u8>,
    pub content_type: u8,
    pub size: i64,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ContentStats {
    pub size: i64,
    pub messages: BTreeMap<MediaReference, i64>,
}

pub type Stats = BTreeMap<u8, ContentStats>;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct AllStats {
    pub total: Stats,
    pub peers: BTreeMap<i64, Stats>,
}

struct Info {
    id: Vec<u8>,
    content_type: u8,
    size: i64,
}

impl Info {
    fn read(bytes: &[u8]) -> Option<Self> {
        let mut reader = Reader::new(bytes);
        reader.take(1)?;
        let length = u16::from_le_bytes(reader.take(2)?.try_into().ok()?);
        let id = reader.take(length.into())?.to_vec();
        Some(Self { id, content_type: reader.take(1)?[0], size: reader.i64()? })
    }

    fn write(&self) -> Vec<u8> {
        let length = u16::try_from(self.id.len()).unwrap_or(u16::MAX);
        let id = &self.id[..length.into()];
        [&[0][..], &length.to_le_bytes(), id, &[self.content_type], &self.size.to_le_bytes()].concat()
    }
}

fn number(key: &[u8], offset: usize) -> i64 {
    i64::from_be_bytes(std::array::from_fn(|index| key[offset + index]))
}

fn hash_at(key: &[u8], offset: usize) -> ItemHash {
    std::array::from_fn(|index| key[offset + index])
}

fn size(value: &[u8]) -> i64 {
    Reader::new(value).i64().unwrap_or(0)
}

fn peer_item(peer: i64, hash: &ItemHash) -> Key {
    Key::from_i64(peer).with_bytes(hash)
}

pub struct StorageBox {
    value_box: ValueBox,
    total_size: i64,
}

impl StorageBox {
    pub fn open(base_path: &str, is_main_process: bool) -> Result<Self, OpenFailure> {
        let path = format!("{base_path}/db");
        let _ = fs::create_dir_all(&path);
        let options = Options {
            is_temporary: false,
            is_read_only: false,
            use_caches: is_main_process,
            remove_on_error: is_main_process,
            encryption: None,
        };
        let mut result = ValueBox::open(&path, options.clone());
        for attempt in 0..2 {
            if result.is_ok() {
                break;
            }
            thread::sleep(Duration::from_millis(100 + 500 * attempt));
            result = ValueBox::open(&path, options.clone());
        }
        if result.is_err() && is_main_process {
            let _ = fs::remove_dir_all(&path);
            result = ValueBox::open(&path, options);
        }
        let mut storage = Self { value_box: result?, total_size: 0 };
        storage.transaction(Self::update_version)?;
        Ok(storage)
    }

    fn transaction<T>(&mut self, body: impl FnOnce(&mut Self) -> T) -> Result<T, sqlite::Error> {
        self.value_box.begin()?;
        let result = body(self);
        self.value_box.commit()?;
        Ok(result)
    }

    fn update_version(&mut self) {
        let version = self.value_box.get(METADATA, &METADATA_KEY);
        if version.as_deref() != Some(CURRENT_VERSION) {
            self.value_box.remove_all(PEER_SIZES);
            let mut items = Vec::new();
            self.value_box.scan_keys(PEER_ITEMS, |key| {
                items.push((number(key, 0), hash_at(key, 8)));
                true
            });
            for (peer, hash) in items {
                if let Some(info) = self.info(&hash) {
                    self.add_peer_size(peer, info.content_type, info.size);
                }
            }
            self.value_box.set(METADATA, &METADATA_KEY, CURRENT_VERSION);
        }
        let mut total = 0;
        self.value_box.scan(SIZES, |_, value| {
            total += size(value);
            true
        });
        self.total_size = total;
    }

    pub fn total_size(&self) -> i64 {
        self.total_size
    }

    pub fn release_memory(&self) {
        self.value_box.release_memory();
    }

    fn info(&self, hash: &ItemHash) -> Option<Info> {
        Info::read(&self.value_box.get(INFO, hash)?)
    }

    fn change_size(&self, spec: TableSpec, key: &[u8], delta: i64) {
        let current = self.value_box.get(spec, key).map_or(0, |value| size(&value));
        self.value_box.set(spec, key, &(current + delta).max(0).to_le_bytes());
    }

    fn add_peer_size(&self, peer: i64, content_type: u8, delta: i64) {
        self.change_size(PEER_SIZES, &Key::from_i64(peer).with_u8(content_type), delta);
    }

    fn add_size(&mut self, content_type: u8, peers: &BTreeSet<i64>, delta: i64) {
        if delta != 0 {
            self.change_size(SIZES, &[content_type], delta);
            self.total_size += delta;
            for peer in peers {
                self.add_peer_size(*peer, content_type, delta);
            }
        }
    }

    fn reference_keys(&self, prefix: &Key) -> Vec<Key> {
        let mut keys = Vec::new();
        self.value_box.range_keys(REFERENCES, prefix, &prefix.successor(), 0, |key| {
            keys.push(Key::from(key));
            true
        });
        keys
    }

    fn peers(&self, hash: &ItemHash) -> BTreeSet<i64> {
        self.reference_keys(&Key::from(&hash[..])).iter().map(|key| number(key, 16)).collect()
    }

    fn add_item(&mut self, reference: MediaReference, id: &[u8], content_type: u8, size: Option<i64>) {
        let hash = md5(id);
        let previous = self.info(&hash);
        let (previous_type, previous_size) =
            previous.as_ref().map_or((content_type, 0), |info| (info.content_type, info.size));
        let id = previous.map_or_else(|| id.to_vec(), |info| info.id);
        let size = size.unwrap_or(previous_size);
        self.value_box.set(INFO, &hash, &Info { id, content_type, size }.write());
        let mut peers = self.peers(&hash);
        if previous_type == content_type {
            self.add_size(content_type, &peers, size - previous_size);
            if size != 0 && !peers.contains(&reference.peer) {
                self.add_peer_size(reference.peer, content_type, size);
            }
        } else {
            self.add_size(previous_type, &peers, -previous_size);
            peers.insert(reference.peer);
            self.add_size(content_type, &peers, size);
        }
        let key = Key::from(&hash[..])
            .with_i64(reference.peer)
            .with_u8(reference.message_namespace)
            .with_i32(reference.message);
        if !self.value_box.exists(REFERENCES, &key) {
            self.value_box.set_or_ignore(REFERENCES, &key, &[]);
            self.value_box.set_or_ignore(PEER_ITEMS, &peer_item(reference.peer, &hash), &[]);
        }
    }

    pub fn add(&mut self, reference: MediaReference, id: &[u8], content_type: u8) -> Result<(), sqlite::Error> {
        self.transaction(|storage| storage.add_item(reference, id, content_type, None))
    }

    pub fn add_all(&mut self, items: &[StoredItem]) -> Result<(), sqlite::Error> {
        self.transaction(|storage| {
            for item in items {
                storage.add_item(item.reference, &item.id, item.content_type, Some(item.size));
            }
        })
    }

    pub fn add_unreferenced(&mut self, items: &[(Vec<u8>, i64)], content_type: u8) -> Result<usize, sqlite::Error> {
        self.transaction(|storage| {
            let mut count = 0;
            for (id, size) in items {
                if !storage.value_box.exists(INFO, &md5(id)) {
                    storage.add_item(MediaReference::NONE, id, content_type, Some(*size));
                    count += 1;
                }
            }
            count
        })
    }

    pub fn set_size(&mut self, id: &[u8], size: i64) -> Result<(), sqlite::Error> {
        self.transaction(|storage| {
            let hash = md5(id);
            let Some(info) = storage.info(&hash) else {
                storage.add_item(MediaReference::NONE, id, 0, Some(size));
                return;
            };
            if info.size != size {
                storage.add_size(info.content_type, &storage.peers(&hash), size - info.size);
                storage.value_box.set(INFO, &hash, &Info { size, ..info }.write());
            }
        })
    }

    fn remove_item(&mut self, hash: &ItemHash) {
        let Some(info) = self.info(hash) else { return };
        self.value_box.remove(INFO, hash, false);
        let mut peers = BTreeSet::new();
        for key in self.reference_keys(&Key::from(&hash[..])) {
            self.value_box.remove(REFERENCES, &key, false);
            let peer = number(&key, 16);
            let item = peer_item(peer, hash);
            if self.value_box.exists(PEER_ITEMS, &item) {
                self.value_box.remove(PEER_ITEMS, &item, false);
                peers.insert(peer);
            }
        }
        self.add_size(info.content_type, &peers, -info.size);
    }

    pub fn remove(&mut self, ids: &[Vec<u8>]) -> Result<(), sqlite::Error> {
        self.transaction(|storage| ids.iter().for_each(|id| storage.remove_item(&md5(id))))
    }

    pub fn reset(&mut self) -> Result<(), sqlite::Error> {
        self.transaction(|storage| {
            for spec in [INFO, REFERENCES, PEER_ITEMS, PEER_SIZES, SIZES, METADATA] {
                storage.value_box.remove_all(spec);
            }
            storage.total_size = 0;
        })
    }

    pub fn peer_ids(&mut self) -> Result<Vec<i64>, sqlite::Error> {
        self.transaction(|storage| {
            let mut peers = Vec::new();
            let mut start = Key::from_i64(0);
            loop {
                let mut next = None;
                storage.value_box.range_keys(PEER_ITEMS, &start, &Key::from_i64(i64::MAX), 1, |key| {
                    next = Some(number(key, 0));
                    false
                });
                let Some(peer) = next else { return peers };
                peers.extend(Some(peer).filter(|peer| *peer != 0));
                start = Key::from_i64(peer).successor();
            }
        })
    }

    fn peer_items(&self, peer: i64, matches: impl Fn(u8) -> bool) -> Vec<Vec<u8>> {
        let prefix = Key::from_i64(peer);
        let mut hashes = Vec::new();
        self.value_box.range_keys(PEER_ITEMS, &prefix, &prefix.successor(), 0, |key| {
            hashes.push(hash_at(key, 8));
            true
        });
        let items = hashes.iter().filter_map(|hash| self.info(hash));
        items.filter(|info| matches(info.content_type)).map(|info| info.id).collect()
    }

    pub fn items(&mut self, peer: i64, matches: impl Fn(u8) -> bool) -> Result<Vec<Vec<u8>>, sqlite::Error> {
        self.transaction(|storage| storage.peer_items(peer, matches))
    }

    pub fn page(
        &mut self,
        after: Option<ItemHash>,
        limit: i64,
    ) -> Result<(Vec<Vec<u8>>, Option<ItemHash>), sqlite::Error> {
        self.transaction(|storage| {
            let start = after.map_or(vec![0], |hash| hash.to_vec());
            let (mut ids, mut last) = (Vec::new(), None);
            storage.value_box.range(INFO, &start, &[0xff; 16], limit, |key, value| {
                last = Some(hash_at(key, 0));
                ids.extend(Info::read(value).map(|info| info.id));
                true
            });
            (ids, last.filter(|last| Some(*last) != after))
        })
    }

    pub fn all(&mut self) -> Result<Vec<ItemReferences>, sqlite::Error> {
        self.transaction(|storage| {
            let mut groups: Vec<(ItemHash, Vec<MediaReference>)> = Vec::new();
            storage.value_box.scan_keys(REFERENCES, |key| {
                let hash = hash_at(key, 0);
                match groups.last_mut().filter(|(last, _)| *last == hash) {
                    Some((_, references)) => references.push(MediaReference::read(key)),
                    None => groups.push((hash, vec![MediaReference::read(key)])),
                }
                true
            });
            let entry = |(hash, references)| storage.info(&hash).map(|info| (info.id, references));
            groups.into_iter().filter_map(entry).collect()
        })
    }

    pub fn references(&mut self, id: &[u8]) -> Result<Vec<MediaReference>, sqlite::Error> {
        self.transaction(|storage| {
            let keys = storage.reference_keys(&Key::from(&md5(id)[..]));
            keys.iter().map(|key| MediaReference::read(key)).collect()
        })
    }

    pub fn stats(&mut self) -> Result<AllStats, sqlite::Error> {
        self.transaction(|storage| {
            let mut stats = AllStats::default();
            storage.value_box.scan(SIZES, |key, value| {
                stats.total.insert(key[0], ContentStats { size: size(value), ..ContentStats::default() });
                true
            });
            storage.value_box.scan(PEER_SIZES, |key, value| {
                let content = ContentStats { size: size(value), ..ContentStats::default() };
                stats.peers.entry(number(key, 0)).or_default().insert(key[8], content);
                true
            });
            let mut items = Vec::new();
            let mut seen = HashSet::new();
            storage.value_box.scan_keys(PEER_ITEMS, |key| {
                let (peer, hash) = (number(key, 0), hash_at(key, 8));
                if peer != 0 && seen.insert(hash) {
                    items.push((peer, hash));
                }
                true
            });
            for (peer, hash) in items {
                let Some(info) = storage.info(&hash).filter(|info| info.size != 0 && info.content_type != 0) else {
                    continue;
                };
                let prefix = Key::from(&hash[..]).with_i64(peer);
                let mut first = None;
                storage.value_box.range_keys(REFERENCES, &prefix, &prefix.successor(), 1, |key| {
                    first = Some(MediaReference::read(key));
                    true
                });
                let Some(reference) = first.filter(|reference| reference.message != 0) else { continue };
                let own = stats.peers.get_mut(&peer).and_then(|stats| stats.get_mut(&info.content_type));
                for content in stats.total.get_mut(&info.content_type).into_iter().chain(own) {
                    *content.messages.entry(reference).or_default() += info.size;
                }
            }
            stats
        })
    }

    pub fn remove_types(
        &mut self,
        peer: Option<i64>,
        content_types: &[u8],
        including: &[Vec<u8>],
        excluding: &[Vec<u8>],
    ) -> Result<Vec<Vec<u8>>, sqlite::Error> {
        self.transaction(|storage| {
            let mut found: HashMap<ItemHash, Vec<u8>> = HashMap::new();
            storage.value_box.scan(INFO, |key, value| {
                if let Some(info) = Info::read(value).filter(|info| content_types.contains(&info.content_type)) {
                    found.insert(hash_at(key, 0), info.id);
                }
                true
            });
            found.extend(including.iter().map(|id| (md5(id), id.clone())));
            let excluding: HashSet<_> = excluding.iter().collect();
            found.retain(|hash, id| {
                !excluding.contains(id) && peer.is_none_or(|peer| storage.peers(hash).contains(&peer))
            });
            found.keys().for_each(|hash| storage.remove_item(hash));
            found.into_values().collect()
        })
    }

    pub fn remove_peers(
        &mut self,
        peers: &[i64],
        including: &[Vec<u8>],
        excluding: &[Vec<u8>],
    ) -> Result<Vec<Vec<u8>>, sqlite::Error> {
        self.transaction(|storage| {
            let mut found: BTreeSet<Vec<u8>> = including.iter().cloned().collect();
            for peer in peers {
                found.extend(storage.peer_items(*peer, |content_type| content_type != u8::MAX));
            }
            excluding.iter().for_each(|id| _ = found.remove(id));
            found.iter().for_each(|id| storage.remove_item(&md5(id)));
            found.into_iter().collect()
        })
    }
}

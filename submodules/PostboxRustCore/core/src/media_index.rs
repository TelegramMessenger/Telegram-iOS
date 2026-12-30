use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::fs;
use std::thread;
use std::time::Duration;

use postbox_sqlite as sqlite;
use postbox_sqlite::crypto::md5;

use crate::buffer::Reader;
use crate::ids::{MessageId, PeerId};
use crate::key::Key;
use crate::value_box::{OpenFailure, Options, TableSpec, ValueBox};

const ITEMS: TableSpec = TableSpec::compact(15);
const REFERENCES: TableSpec = TableSpec::compact(16);
const PEER_ITEMS: TableSpec = TableSpec::compact(17);
const PEER_SIZES: TableSpec = TableSpec::compact(19);
const SIZES: TableSpec = TableSpec::compact(20);
const METADATA: TableSpec = TableSpec::compact(21);
const TABLES: [TableSpec; 6] = [ITEMS, REFERENCES, PEER_ITEMS, PEER_SIZES, SIZES, METADATA];

const VERSION_KEY: [u8; 2] = [0, 0];
const VERSION: &[u8] = br#"{"version":2}"#;
const NO_PEER: i64 = 0;
const RETRY_DELAYS: [u64; 3] = [100, 600, 1100];

type Hash = [u8; 16];
pub type ResourceId = Vec<u8>;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct MediaReference {
    pub peer: i64,
    pub namespace: u8,
    pub message: i32,
}

impl MediaReference {
    const NONE: Self = Self { peer: NO_PEER, namespace: 0, message: 0 };
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct MediaEntry {
    pub id: ResourceId,
    pub references: Vec<MediaReference>,
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct ContentSize {
    pub size: i64,
    pub messages: BTreeMap<MessageId, i64>,
}

pub type ContentSizes = BTreeMap<u8, ContentSize>;

#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct MediaSizes {
    pub total: ContentSizes,
    pub peers: BTreeMap<PeerId, ContentSizes>,
}

pub struct NewMedia {
    pub reference: MediaReference,
    pub id: ResourceId,
    pub content_type: u8,
    pub size: i64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
struct Item {
    id: ResourceId,
    content_type: u8,
    size: i64,
}

impl Item {
    fn from_bytes(bytes: &[u8]) -> Option<Self> {
        let input = &mut Reader::new(bytes);
        let length = input.take(3)?;
        let id = input.take(usize::from(u16::from_le_bytes([length[1], length[2]])))?.to_vec();
        let content_type = input.take(1)?[0];
        Some(Self { id, content_type, size: input.i64()? })
    }

    fn to_bytes(&self) -> Vec<u8> {
        let length = u16::try_from(self.id.len()).unwrap_or(u16::MAX);
        let id = &self.id[..usize::from(length)];
        [&[0], &length.to_le_bytes()[..], id, &[self.content_type], &self.size.to_le_bytes()].concat()
    }
}

fn hash_at(key: &[u8], offset: usize) -> Hash {
    key[offset..offset + 16].try_into().expect("a hash")
}

fn peer_at(key: &[u8], offset: usize) -> i64 {
    i64::from_be_bytes(key[offset..offset + 8].try_into().expect("a peer"))
}

fn reference(key: &[u8]) -> MediaReference {
    let message = i32::from_be_bytes(key[25..29].try_into().expect("a message"));
    MediaReference { peer: peer_at(key, 16), namespace: key[24], message }
}

fn size(value: &[u8]) -> i64 {
    value.try_into().map_or(0, i64::from_le_bytes)
}

type Work = Box<dyn FnOnce(&mut MediaIndex)>;
type SizeObserver = Box<dyn FnMut(i64)>;

pub struct MediaIndex {
    value_box: ValueBox,
    total_size: i64,
    size_observer: Option<SizeObserver>,
    delayed: Option<Vec<Work>>,
}

impl MediaIndex {
    pub fn open(folder: &str, is_owner: bool) -> Result<Self, OpenFailure> {
        let folder = format!("{folder}/db");
        let open = || {
            let _ = fs::create_dir_all(&folder);
            let options = Options {
                is_temporary: false,
                is_read_only: false,
                use_caches: is_owner,
                remove_on_error: is_owner,
                encryption: None,
            };
            ValueBox::open(&folder, options)
        };
        let mut opened = open();
        for delay in RETRY_DELAYS {
            if opened.is_ok() {
                break;
            }
            thread::sleep(Duration::from_millis(delay));
            opened = open();
        }
        if opened.is_err() && is_owner {
            let _ = fs::remove_dir_all(&folder);
            opened = open();
        }
        let value_box = opened?;
        if is_owner {
            value_box.write_only_at_commit();
        }
        let mut index = Self { value_box, total_size: 0, size_observer: None, delayed: None };
        index.write(|index| {
            if index.value_box.get(METADATA, &VERSION_KEY).as_deref() != Some(VERSION) {
                index.count_peer_sizes();
                index.value_box.set(METADATA, &VERSION_KEY, VERSION);
            }
            index.value_box.scan(SIZES, |_, value| {
                index.total_size += size(value);
                true
            });
        })?;
        Ok(index)
    }

    pub fn release_memory(&self) {
        self.value_box.release_memory();
    }

    pub fn total_size(&self) -> i64 {
        self.total_size
    }

    pub fn observe_total_size(&mut self, mut observer: SizeObserver) {
        observer(self.total_size);
        self.size_observer = Some(observer);
    }

    pub fn when_allowed(&mut self, work: impl FnOnce(&mut Self) + 'static) {
        match &mut self.delayed {
            Some(delayed) => delayed.push(Box::new(work)),
            None => work(self),
        }
    }

    pub fn allow_transactions(&mut self, is_allowed: bool) {
        if is_allowed {
            self.delayed.take().into_iter().flatten().for_each(|work| work(self));
        } else {
            self.delayed.get_or_insert_default();
        }
    }

    fn write<R>(&mut self, change: impl FnOnce(&mut Self) -> R) -> Result<R, sqlite::Error> {
        let before = self.total_size;
        self.value_box.begin()?;
        let result = change(self);
        if let Err(error) = self.value_box.commit() {
            self.total_size = before;
            return Err(error);
        }
        if let Some(observer) = self.size_observer.as_mut().filter(|_| before != self.total_size) {
            observer(self.total_size);
        }
        Ok(result)
    }

    fn read<R>(&self, read: impl FnOnce(&Self) -> R) -> Result<R, sqlite::Error> {
        self.value_box.begin()?;
        let result = read(self);
        self.value_box.commit()?;
        Ok(result)
    }

    fn count_peer_sizes(&self) {
        self.value_box.remove_all(PEER_SIZES);
        let mut rows = Vec::new();
        self.value_box.scan_keys(PEER_ITEMS, |key| {
            rows.push((peer_at(key, 0), hash_at(key, 8)));
            true
        });
        for (peer, hash) in rows {
            if let Some(item) = self.item(&hash) {
                self.add_peer_size(peer, item.content_type, item.size);
            }
        }
    }

    fn change_size(&self, table: TableSpec, key: &[u8], change: i64) -> i64 {
        if change == 0 {
            return 0;
        }
        let old = self.value_box.get(table, key).map_or(0, |value| size(&value));
        let new = (old + change).max(0);
        self.value_box.set(table, key, &new.to_le_bytes());
        new - old
    }

    fn add_peer_size(&self, peer: i64, content_type: u8, change: i64) {
        self.change_size(PEER_SIZES, &Key::from_i64(peer).with_u8(content_type), change);
    }

    fn add_size(&mut self, content_type: u8, change: i64) {
        self.total_size += self.change_size(SIZES, &[content_type], change);
    }

    fn item(&self, hash: &Hash) -> Option<Item> {
        Item::from_bytes(&self.value_box.get(ITEMS, hash)?)
    }

    fn references_of(&self, hash: &Hash) -> Vec<MediaReference> {
        let start = Key::new().with_bytes(hash);
        let mut references = Vec::new();
        self.value_box.range_keys(REFERENCES, &start, &start.successor(), 0, |key| {
            references.push(reference(key));
            true
        });
        references
    }

    fn peers_of(&self, hash: &Hash) -> BTreeSet<i64> {
        self.references_of(hash).iter().map(|reference| reference.peer).collect()
    }

    fn replace(&mut self, hash: &Hash, old: Option<&Item>, new: &Item, peers: &BTreeSet<i64>) {
        if let Some(old) = old {
            self.add_size(old.content_type, -old.size);
            peers.iter().for_each(|peer| self.add_peer_size(*peer, old.content_type, -old.size));
        }
        self.value_box.set(ITEMS, hash, &new.to_bytes());
        self.add_size(new.content_type, new.size);
        peers.iter().for_each(|peer| self.add_peer_size(*peer, new.content_type, new.size));
    }

    fn put(&mut self, reference: MediaReference, id: &[u8], content_type: u8, size: Option<i64>) {
        let hash = md5(id);
        let old = self.item(&hash);
        let peers = self.peers_of(&hash);
        let size = size.or(old.as_ref().map(|old| old.size)).unwrap_or(0);
        let new = Item { id: old.as_ref().map_or(id, |old| &old.id).to_vec(), content_type, size };
        if old.as_ref() != Some(&new) {
            self.replace(&hash, old.as_ref(), &new, &peers);
        }
        if !peers.contains(&reference.peer) {
            self.add_peer_size(reference.peer, content_type, size);
            self.value_box.set_or_ignore(PEER_ITEMS, &Key::from_i64(reference.peer).with_bytes(&hash), &[]);
        }
        let message = Key::new().with_bytes(&hash).with_i64(reference.peer).with_u8(reference.namespace);
        self.value_box.set_or_ignore(REFERENCES, &message.with_i32(reference.message), &[]);
    }

    pub fn add(&mut self, reference: MediaReference, id: &[u8], content_type: u8) -> Result<(), sqlite::Error> {
        self.write(|index| index.put(reference, id, content_type, None))
    }

    pub fn add_all(&mut self, items: &[NewMedia]) -> Result<(), sqlite::Error> {
        self.write(|index| {
            for item in items {
                index.put(item.reference, &item.id, item.content_type, Some(item.size));
            }
        })
    }

    pub fn add_unknown(&mut self, items: &[(ResourceId, i64)], content_type: u8) -> Result<usize, sqlite::Error> {
        self.write(|index| {
            let mut count = 0;
            for (id, size) in items {
                if !index.value_box.exists(ITEMS, &md5(id)) {
                    index.put(MediaReference::NONE, id, content_type, Some(*size));
                    count += 1;
                }
            }
            count
        })
    }

    pub fn set_size(&mut self, id: &[u8], size: i64) -> Result<(), sqlite::Error> {
        self.write(|index| {
            let hash = md5(id);
            match index.item(&hash) {
                Some(old) if old.size == size => {}
                Some(old) => {
                    let peers = index.peers_of(&hash);
                    index.replace(&hash, Some(&old), &Item { size, ..old.clone() }, &peers);
                }
                None => index.put(MediaReference::NONE, id, 0, Some(size)),
            }
        })
    }

    fn forget(&mut self, hash: &Hash) {
        let Some(item) = self.item(hash) else { return };
        self.value_box.remove(ITEMS, hash, false);
        self.add_size(item.content_type, -item.size);
        for peer in self.peers_of(hash) {
            self.value_box.remove(PEER_ITEMS, &Key::from_i64(peer).with_bytes(hash), false);
            self.add_peer_size(peer, item.content_type, -item.size);
        }
        let start = Key::new().with_bytes(hash);
        self.value_box.remove_range(REFERENCES, &start, &start.successor());
    }

    pub fn remove(&mut self, ids: &[ResourceId]) -> Result<(), sqlite::Error> {
        self.write(|index| ids.iter().for_each(|id| index.forget(&md5(id))))
    }

    fn remove_except(&mut self, items: BTreeMap<Hash, ResourceId>, kept: &[ResourceId]) -> Vec<ResourceId> {
        let kept: HashSet<&ResourceId> = kept.iter().collect();
        let removed: Vec<_> = items.into_iter().filter(|(_, id)| !kept.contains(id)).collect();
        let _ = self.write(|index| removed.iter().for_each(|(hash, _)| index.forget(hash)));
        removed.into_iter().map(|(_, id)| id).collect()
    }

    pub fn remove_types(
        &mut self,
        peer: Option<i64>,
        content_types: &[u8],
        also: &[ResourceId],
        kept: &[ResourceId],
    ) -> Result<Vec<ResourceId>, sqlite::Error> {
        let items = self.read(|index| {
            let found = match peer {
                Some(peer) => index.items_of(peer),
                None => index.items(),
            };
            let found = found.into_iter().filter(|item| content_types.contains(&item.content_type)).map(|item| item.id);
            let also = also.iter().filter(|id| peer.is_none_or(|peer| index.peers_of(&md5(id)).contains(&peer)));
            found.chain(also.cloned()).map(|id| (md5(&id), id)).collect()
        })?;
        Ok(self.remove_except(items, kept))
    }

    pub fn remove_peers(
        &mut self,
        peers: &[i64],
        also: &[ResourceId],
        kept: &[ResourceId],
    ) -> Result<Vec<ResourceId>, sqlite::Error> {
        let items = self.read(|index| {
            let found = peers.iter().flat_map(|peer| index.items_of(*peer)).map(|item| item.id);
            found.chain(also.iter().cloned()).map(|id| (md5(&id), id)).collect()
        })?;
        Ok(self.remove_except(items, kept))
    }

    pub fn reset(&mut self) -> Result<(), sqlite::Error> {
        self.write(|index| {
            for table in TABLES.into_iter().filter(|table| index.value_box.has_table(*table)) {
                index.value_box.remove_all(table);
            }
            index.total_size = 0;
        })
    }

    pub fn peers(&self) -> Result<Vec<i64>, sqlite::Error> {
        self.read(|index| {
            let mut peers = Vec::new();
            let mut start = Key::from_i64(NO_PEER).successor();
            let mut last = None;
            loop {
                index.value_box.range_keys(PEER_ITEMS, &start, &Key::from_i64(i64::MAX), 1, |key| {
                    last = Some(peer_at(key, 0));
                    true
                });
                let Some(peer) = last.take() else { return peers };
                peers.push(peer);
                start = Key::from_i64(peer).successor();
            }
        })
    }

    fn items(&self) -> Vec<Item> {
        let mut items = Vec::new();
        self.value_box.scan(ITEMS, |_, value| {
            items.extend(Item::from_bytes(value));
            true
        });
        items
    }

    fn items_of(&self, peer: i64) -> Vec<Item> {
        let start = Key::from_i64(peer);
        let mut hashes = Vec::new();
        self.value_box.range_keys(PEER_ITEMS, &start, &start.clone().with_bytes(&[0xff; 17]), 0, |key| {
            hashes.push(hash_at(key, 8));
            true
        });
        hashes.iter().filter_map(|hash| self.item(hash)).collect()
    }

    pub fn ids_of(&self, peer: i64, has_type: impl Fn(u8) -> bool) -> Result<Vec<ResourceId>, sqlite::Error> {
        self.read(|index| {
            let items = index.items_of(peer).into_iter().filter(|item| has_type(item.content_type));
            items.map(|item| item.id).collect()
        })
    }

    pub fn page(&self, after: Option<Hash>, limit: usize) -> Result<(Vec<ResourceId>, Option<Hash>), sqlite::Error> {
        self.read(|index| {
            let start = after.map_or(vec![0], |hash| hash.to_vec());
            let (mut ids, mut last) = (Vec::new(), None);
            index.value_box.range(ITEMS, &start, &[0xff; 16], limit as i64, |key, value| {
                last = Some(hash_at(key, 0));
                ids.extend(Item::from_bytes(value).map(|item| item.id));
                true
            });
            (ids, last)
        })
    }

    pub fn entries(&self, ids: &[ResourceId]) -> Result<Vec<MediaEntry>, sqlite::Error> {
        self.read(|index| {
            let entries = ids.iter().map(|id| MediaEntry { id: id.clone(), references: index.references_of(&md5(id)) });
            entries.filter(|entry| !entry.references.is_empty()).collect()
        })
    }

    pub fn all_but_last(&self) -> Result<Vec<MediaEntry>, sqlite::Error> {
        self.read(|index| {
            let mut found: Vec<(Hash, Vec<MediaReference>)> = Vec::new();
            index.value_box.scan_keys(REFERENCES, |key| {
                let hash = hash_at(key, 0);
                match found.last_mut().filter(|(last, _)| *last == hash) {
                    Some((_, references)) => references.push(reference(key)),
                    None => found.push((hash, vec![reference(key)])),
                }
                true
            });
            found.pop();
            let entry = |(hash, references)| Some(MediaEntry { id: index.item(&hash)?.id, references });
            found.into_iter().filter_map(entry).collect()
        })
    }

    pub fn sizes(&self) -> Result<MediaSizes, sqlite::Error> {
        self.read(|index| {
            let mut sizes = MediaSizes::default();
            index.value_box.scan(SIZES, |key, value| {
                sizes.total.entry(key[0]).or_default().size = size(value);
                true
            });
            index.value_box.scan(PEER_SIZES, |key, value| {
                let peer = sizes.peers.entry(PeerId::from_i64(peer_at(key, 0))).or_default();
                peer.entry(key[8]).or_default().size = size(value);
                true
            });
            let mut owners = HashMap::new();
            index.value_box.scan_keys(REFERENCES, |key| {
                if peer_at(key, 16) != NO_PEER {
                    owners.entry(hash_at(key, 0)).or_insert_with(|| reference(key));
                }
                true
            });
            index.value_box.scan(ITEMS, |key, value| {
                let item = Item::from_bytes(value).filter(|item| item.size != 0 && item.content_type != 0);
                let owner = owners.get(&hash_at(key, 0)).filter(|owner| owner.message != 0);
                if let Some((item, owner)) = item.zip(owner) {
                    let peer = PeerId::from_i64(owner.peer);
                    let message = MessageId { peer, namespace: owner.namespace.into(), id: owner.message };
                    let peer_sizes = sizes.peers.get_mut(&peer).and_then(|sizes| sizes.get_mut(&item.content_type));
                    for sizes in sizes.total.get_mut(&item.content_type).into_iter().chain(peer_sizes) {
                        *sizes.messages.entry(message).or_default() += item.size;
                    }
                }
                true
            });
            sizes
        })
    }
}

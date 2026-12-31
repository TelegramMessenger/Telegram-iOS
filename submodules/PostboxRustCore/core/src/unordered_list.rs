use std::collections::BTreeMap;
use std::rc::Rc;

use crate::host::Object;
use crate::key::Key;
use crate::value_box::{TableSpec, ValueBox};

const META_INFO: u8 = 0;
const ENTRIES: u8 = 1;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UnorderedEntry {
    pub id: Key,
    pub hash: i64,
    pub contents: Object,
}

pub struct UnorderedDifference {
    pub meta_info: Option<Object>,
    pub added: Vec<Key>,
    pub removed: Vec<UnorderedEntry>,
    pub updated: Vec<UnorderedEntry>,
}

pub struct UnorderedListTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

fn meta_key(tag: &Key) -> Key {
    Key::new().with_u8(META_INFO).with_bytes(tag)
}

fn entry_key(tag: &Key, id: &[u8]) -> Key {
    Key::new().with_u8(ENTRIES).with_bytes(tag).with_bytes(id)
}

impl UnorderedListTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::binary(id) }
    }

    pub fn meta_info(&self, tag: &Key) -> Option<Object> {
        self.value_box.get(self.spec, &meta_key(tag))
    }

    pub fn scan(&self, tag: &Key) -> Vec<UnorderedEntry> {
        let mut entries = Vec::new();
        let (start, end) = (entry_key(tag, &[]), entry_key(&tag.successor(), &[]));
        self.value_box.range(self.spec, &start, &end, 0, |key, value| {
            if let Some((hash, contents)) = value.split_first_chunk::<8>() {
                let id = Key::from(&key[1 + tag.len()..]);
                entries.push(UnorderedEntry { id, hash: i64::from_le_bytes(*hash), contents: contents.to_vec() });
            }
            true
        });
        entries
    }

    pub fn difference(&self, tag: &Key, proposed: &BTreeMap<Key, i64>) -> UnorderedDifference {
        let current: BTreeMap<Key, UnorderedEntry> =
            self.scan(tag).into_iter().map(|entry| (entry.id.clone(), entry)).collect();
        let added = proposed.keys().filter(|id| !current.contains_key(*id)).cloned().collect();
        let (mut removed, mut updated) = (Vec::new(), Vec::new());
        for (id, entry) in current {
            match proposed.get(&id) {
                None => removed.push(entry),
                Some(hash) if *hash != entry.hash => updated.push(entry),
                Some(_) => {}
            }
        }
        UnorderedDifference { meta_info: self.meta_info(tag), added, removed, updated }
    }

    pub fn apply(
        &self,
        tag: &Key,
        previous: Option<&[u8]>,
        updated: &[u8],
        set: &[UnorderedEntry],
        remove: &[Key],
    ) -> bool {
        if self.meta_info(tag).as_deref() != previous {
            return false;
        }
        self.value_box.set(self.spec, &meta_key(tag), updated);
        for entry in set {
            let mut value = entry.hash.to_le_bytes().to_vec();
            value.extend_from_slice(&entry.contents);
            self.value_box.set(self.spec, &entry_key(tag, &entry.id), &value);
        }
        for id in remove {
            self.value_box.remove(self.spec, &entry_key(tag, id), false);
        }
        true
    }
}

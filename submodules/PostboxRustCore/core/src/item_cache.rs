use std::collections::BTreeSet;
use std::rc::Rc;

use crate::key::Key;
use crate::value_box::{TableSpec, ValueBox};

#[derive(Debug, Clone, PartialEq, Eq, PartialOrd, Ord)]
pub struct CacheEntryId {
    pub collection: i8,
    pub key: Key,
}

pub struct ItemCacheTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

fn item_key(collection: i8, key: &[u8]) -> Key {
    Key::new().with_i8(0).with_i8(collection).with_bytes(key)
}

impl ItemCacheTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::binary(id) }
    }

    pub fn put(&self, id: &CacheEntryId, value: &[u8]) {
        self.value_box.set(self.spec, &item_key(id.collection, &id.key), value);
    }

    pub fn get(&self, id: &CacheEntryId) -> Option<Vec<u8>> {
        self.value_box.get(self.spec, &item_key(id.collection, &id.key))
    }

    pub fn remove(&self, id: &CacheEntryId) {
        self.value_box.remove(self.spec, &item_key(id.collection, &id.key), false);
    }

    pub fn remove_all(&self, collection: i8) {
        let start = item_key(collection, &[]);
        self.value_box.remove_range(self.spec, &start, &start.successor());
    }
}

pub struct CachedItemView {
    id: CacheEntryId,
    value: Option<Vec<u8>>,
}

impl CachedItemView {
    pub fn new(table: &ItemCacheTable, id: CacheEntryId) -> Self {
        Self { value: table.get(&id), id }
    }

    pub fn value(&self) -> Option<&[u8]> {
        self.value.as_deref()
    }

    pub fn replay(&mut self, table: &ItemCacheTable, updated: &BTreeSet<CacheEntryId>) -> bool {
        let changed = updated.contains(&self.id);
        if changed {
            self.value = table.get(&self.id);
        }
        changed
    }
}

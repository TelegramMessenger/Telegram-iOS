use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::rc::Rc;

use crate::key::Key;
use crate::value_box::{TableSpec, ValueBox};

pub struct PreferencesOperation {
    pub key: Key,
    pub value: Option<Vec<u8>>,
}

pub struct PreferencesTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    cached: RefCell<HashMap<Key, Option<Vec<u8>>>>,
    updated: RefCell<BTreeSet<Key>>,
}

impl PreferencesTable {
    pub fn new(value_box: Rc<ValueBox>, spec: TableSpec) -> Self {
        Self { value_box, spec, cached: RefCell::default(), updated: RefCell::default() }
    }

    pub fn enumerate(&self, mut entry: impl FnMut(&[u8]) -> bool) {
        self.value_box.scan(self.spec, |_, value| entry(value));
    }

    pub fn get(&self, key: &Key) -> Option<Vec<u8>> {
        if let Some(value) = self.cached.borrow().get(key) {
            return value.clone();
        }
        let value = self.value_box.get(self.spec, key);
        self.cached.borrow_mut().insert(key.clone(), value.clone());
        value
    }

    pub fn stored(&self) -> PreferencesSnapshot {
        let mut entries = PreferencesSnapshot::new();
        self.value_box.scan(self.spec, |key, value| {
            entries.insert(Key::from(key), value.to_vec());
            true
        });
        entries
    }

    pub fn clear(&self) {
        for key in self.stored().into_keys() {
            self.value_box.remove(self.spec, &key, false);
        }
        self.cached.take();
        self.updated.take();
    }

    pub fn keys_with_prefix(&self, prefix: &Key) -> Vec<Key> {
        let mut result = Vec::new();
        self.value_box.range_keys(self.spec, prefix, &prefix.successor(), 100_000, |key| {
            result.push(Key::from(key));
            true
        });
        result
    }

    pub fn set(&self, key: Key, value: Option<Vec<u8>>, operations: &mut Vec<PreferencesOperation>) {
        self.cached.borrow_mut().insert(key.clone(), value.clone());
        self.updated.borrow_mut().insert(key.clone());
        operations.push(PreferencesOperation { key, value });
    }

    pub fn clear_memory_cache(&self) {
        let updated = self.updated.borrow();
        self.cached.borrow_mut().retain(|key, _| updated.contains(key));
    }

    pub fn before_commit(&self) {
        let cached = self.cached.borrow();
        for key in self.updated.take() {
            match cached.get(&key) {
                Some(Some(value)) => self.value_box.set(self.spec, &key, value),
                Some(None) => self.value_box.remove(self.spec, &key, false),
                None => {}
            }
        }
    }
}

pub type PreferencesSnapshot = BTreeMap<Key, Vec<u8>>;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum PreferencesSelection {
    Keys(BTreeSet<Key>),
    Prefix(Key),
}

pub struct PreferencesView {
    selection: PreferencesSelection,
    values: PreferencesSnapshot,
}

impl PreferencesView {
    pub fn new(table: &PreferencesTable, selection: PreferencesSelection) -> Self {
        let keys = match &selection {
            PreferencesSelection::Keys(keys) => keys.iter().cloned().collect(),
            PreferencesSelection::Prefix(prefix) => table.keys_with_prefix(prefix),
        };
        let values = keys.into_iter().filter_map(|key| table.get(&key).map(|value| (key, value))).collect();
        Self { selection, values }
    }

    pub fn values(&self) -> &PreferencesSnapshot {
        &self.values
    }

    pub fn replay(&mut self, operations: &[PreferencesOperation]) -> bool {
        let mut updated = false;
        for PreferencesOperation { key, value } in operations {
            let selected = match &self.selection {
                PreferencesSelection::Keys(keys) => keys.contains(key),
                PreferencesSelection::Prefix(prefix) => prefix.is_prefix_of(key),
            };
            if !selected || self.values.get(key) == value.as_ref() {
                continue;
            }
            match value {
                Some(value) => self.values.insert(key.clone(), value.clone()),
                None => self.values.remove(key),
            };
            updated = true;
        }
        updated
    }
}

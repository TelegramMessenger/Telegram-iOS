use std::borrow::Borrow;
use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::marker::PhantomData;
use std::rc::Rc;

use crate::buffer::Reader;
use crate::key::Key;
use crate::value_box::{TableSpec, ValueBox};

pub trait Reference: Ord + Copy {
    fn read(reader: &mut Reader) -> Option<Self>;
    fn write(&self, buffer: &mut Vec<u8>);
}

struct Entry<T> {
    references: Vec<T>,
    updated: bool,
}

pub struct ReverseIndexTable<T> {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    cached: RefCell<BTreeMap<Key, Entry<T>>>,
    marker: PhantomData<T>,
}

fn token_key(namespace: Option<i32>, token: &[u8]) -> Key {
    match namespace {
        Some(namespace) => Key::new().with_i32(namespace).with_bytes(token),
        None => Key::from(token),
    }
}

fn decode<T: Reference>(value: &[u8]) -> Vec<T> {
    let mut reader = Reader::new(value);
    std::iter::from_fn(|| T::read(&mut reader)).collect()
}

impl<T: Reference> ReverseIndexTable<T> {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id), cached: RefCell::default(), marker: PhantomData }
    }

    fn change(&self, key: Key, change: impl FnOnce(&mut Vec<T>) -> bool) {
        let mut cached = self.cached.borrow_mut();
        let entry = cached.entry(key).or_insert_with_key(|key| Entry {
            references: self.value_box.get(self.spec, key).map(|value| decode(&value)).unwrap_or_default(),
            updated: false,
        });
        entry.updated |= change(&mut entry.references);
    }

    pub fn add<K: Borrow<[u8]>>(&self, namespace: Option<i32>, reference: T, tokens: &[K]) {
        for token in tokens {
            self.change(token_key(namespace, token.borrow()), |references| {
                references.binary_search(&reference).map_err(|index| references.insert(index, reference)).is_err()
            });
        }
    }

    pub fn remove<K: Borrow<[u8]>>(&self, namespace: Option<i32>, reference: T, tokens: &[K]) {
        for token in tokens {
            self.change(token_key(namespace, token.borrow()), |references| {
                references.binary_search(&reference).map(|index| references.remove(index)).is_ok()
            });
        }
    }

    fn prefixed(&self, key: &Key) -> BTreeSet<T> {
        let cached = self.cached.borrow();
        let entries = cached.range::<Key, _>(key..).take_while(|(found, _)| key.is_prefix_of(found));
        let mut result: BTreeSet<T> = entries.flat_map(|(_, entry)| entry.references.iter().copied()).collect();
        self.value_box.range(self.spec, &key.predecessor(), &key.successor(), 0, |found, value| {
            if key.is_prefix_of(found) && !cached.contains_key(found) {
                result.extend(decode::<T>(value));
            }
            true
        });
        result
    }

    pub fn matching(&self, namespace: Option<i32>, tokens: &[Key], union: bool) -> BTreeSet<T> {
        let mut result: Option<BTreeSet<T>> = None;
        for token in tokens {
            if !union && result.as_ref().is_some_and(BTreeSet::is_empty) {
                break;
            }
            let current = self.prefixed(&token_key(namespace, token));
            result = Some(match result {
                None => current,
                Some(previous) if union => &previous | &current,
                Some(previous) => &previous & &current,
            });
        }
        result.unwrap_or_default()
    }

    pub fn exact(&self, namespace: Option<i32>, token: &Key) -> Vec<T> {
        let key = token_key(namespace, token);
        match self.cached.borrow().get(&key) {
            Some(entry) => entry.references.clone(),
            None => self.value_box.get(self.spec, &key).map(|value| decode(&value)).unwrap_or_default(),
        }
    }

    pub fn before_commit(&self) {
        for (key, entry) in self.cached.take() {
            if !entry.updated {
                continue;
            }
            if entry.references.is_empty() {
                self.value_box.remove(self.spec, &key, false);
            } else {
                let mut value = Vec::new();
                entry.references.iter().for_each(|reference| reference.write(&mut value));
                self.value_box.set(self.spec, &key, &value);
            }
        }
    }
}

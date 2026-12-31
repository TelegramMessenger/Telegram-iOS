use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::buffer::Reader;
use crate::host::{Host, PeerName, Transliteration};
use crate::ids::PeerId;
use crate::key::Key;
use crate::peers::{peer_key, PeerTables};
use crate::reverse_index::{Reference, ReverseIndexTable};
use crate::value_box::{TableSpec, ValueBox};

#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct NameCategories(i32);

impl NameCategories {
    pub const CHATS: Self = Self(1);
    pub const CONTACTS: Self = Self(2);

    fn with(self, category: Self, is_included: bool) -> Self {
        Self(if is_included { self.0 | category.0 } else { self.0 & !category.0 })
    }

    fn is_empty(self) -> bool {
        self.0 == 0
    }
}

#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
struct PeerReference(i64);

impl Reference for PeerReference {
    fn read(reader: &mut Reader) -> Option<Self> {
        reader.i64().map(Self)
    }

    fn write(&self, buffer: &mut Vec<u8>) {
        buffer.extend_from_slice(&self.0.to_le_bytes());
    }
}

#[derive(Default)]
struct Entry {
    categories: NameCategories,
    tokens: Vec<Key>,
}

impl Entry {
    fn read(value: &[u8]) -> Self {
        let mut reader = Reader::new(value);
        let categories = NameCategories(reader.i32().unwrap_or(0));
        let count = reader.i32().unwrap_or(0);
        let mut token = || {
            let length = usize::try_from(reader.i32()?).ok()?;
            let token = Key::from(reader.take(length)?);
            reader.take(length % 4)?;
            Some(token)
        };
        Self { categories, tokens: (0..count).map_while(|_| token()).collect() }
    }

    fn write(&self) -> Vec<u8> {
        let mut value = self.categories.0.to_le_bytes().to_vec();
        value.extend_from_slice(&(self.tokens.len() as i32).to_le_bytes());
        for token in &self.tokens {
            value.extend_from_slice(&(token.len() as i32).to_le_bytes());
            value.extend_from_slice(token);
            value.resize(value.len() + token.len() % 4, 0);
        }
        value
    }
}

#[derive(Default)]
struct Update {
    initial: Entry,
    categories: Option<NameCategories>,
    name: Option<PeerName>,
}

pub struct PeerNameTables {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    tokens: ReverseIndexTable<PeerReference>,
    updates: RefCell<BTreeMap<PeerId, Update>>,
}

impl PeerNameTables {
    pub fn new(value_box: Rc<ValueBox>, names: i32, tokens: i32) -> Self {
        let tokens = ReverseIndexTable::new(value_box.clone(), tokens);
        Self { value_box, spec: TableSpec::int64(names), tokens, updates: RefCell::default() }
    }

    fn update(&self, peer: PeerId, update: impl FnOnce(&mut Update)) {
        let mut updates = self.updates.borrow_mut();
        update(updates.entry(peer).or_insert_with(|| {
            let value = self.value_box.get(self.spec, &peer_key(peer));
            Update { initial: value.map(|value| Entry::read(&value)).unwrap_or_default(), ..Update::default() }
        }));
    }

    pub fn set_category(&self, peer: PeerId, category: NameCategories, is_included: bool) {
        self.update(peer, |update| {
            let current = update.categories.unwrap_or(update.initial.categories);
            update.categories = Some(current.with(category, is_included));
        });
    }

    pub fn set_name(&self, peer: PeerId, name: PeerName) {
        self.update(peer, |update| update.name = Some(name));
    }

    pub fn matching(&self, host: &dyn Host, query: &str) -> BTreeSet<PeerId> {
        let regular = host.tokens(query, Transliteration::None);
        let transliterated = host.tokens(query, Transliteration::Transliterated);
        let mut found = self.tokens.matching(None, &regular, false);
        if transliterated != regular {
            found.append(&mut self.tokens.matching(None, &transliterated, false));
        }
        found.into_iter().map(|reference| PeerId::from_i64(reference.0)).collect()
    }

    fn current_tokens(peer: PeerId, name: Option<&PeerName>, peers: &PeerTables) -> Vec<Key> {
        let host = &**peers.host();
        if let Some(name) = name {
            return name.tokens(host);
        }
        let named = peers.peer(peer).and_then(|peer| match peer.associated {
            Some(associated) => peers.peer(associated),
            None => Some(peer),
        });
        named.map(|peer| peer.name.tokens(host)).unwrap_or_default()
    }

    pub fn before_commit(&self, peers: &PeerTables) {
        for (peer, Update { initial, categories, name }) in self.updates.take() {
            let categories = match categories {
                Some(categories) => categories,
                None if name.is_none() || initial.categories.is_empty() => continue,
                None => initial.categories,
            };
            let reference = PeerReference(peer.to_i64());
            let was_empty = initial.categories.is_empty();
            if categories.is_empty() && !was_empty {
                self.tokens.remove(None, reference, &initial.tokens);
                self.value_box.remove(self.spec, &peer_key(peer), false);
                continue;
            }
            let is_added = was_empty && !categories.is_empty();
            let tokens = if is_added || name.is_some() {
                if !is_added {
                    self.tokens.remove(None, reference, &initial.tokens);
                }
                let tokens = Self::current_tokens(peer, name.as_ref(), peers);
                self.tokens.add(None, reference, &tokens);
                tokens
            } else {
                initial.tokens
            };
            self.value_box.set(self.spec, &peer_key(peer), &Entry { categories, tokens }.write());
        }
        self.tokens.before_commit();
    }
}

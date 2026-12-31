use std::rc::Rc;

use crate::ids::PeerId;
use crate::key::Key;
use crate::peers::peer_key;
use crate::postbox::{Changes, Tables, Transaction};
use crate::value_box::{TableSpec, ValueBox};
use crate::view::{assign, View};

pub struct EntryTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

impl EntryTable {
    pub fn new(value_box: Rc<ValueBox>, spec: TableSpec) -> Self {
        Self { value_box, spec }
    }

    pub fn get(&self, key: &Key) -> Option<Vec<u8>> {
        self.value_box.get(self.spec, key)
    }

    pub fn set(&self, key: &Key, value: Option<&[u8]>) {
        match value {
            Some(value) => self.value_box.set(self.spec, key, value),
            None => self.value_box.remove(self.spec, key, false),
        }
    }

    pub fn keys(&self) -> Vec<Key> {
        let mut keys = Vec::new();
        self.value_box.scan_keys(self.spec, |key| {
            keys.push(key.into());
            true
        });
        keys
    }

    pub fn enumerate(&self, each: impl FnMut(&[u8], &[u8]) -> bool) {
        self.value_box.scan(self.spec, each);
    }
}

impl Transaction<'_> {
    pub fn set_account_state(&mut self, state: Vec<u8>) {
        self.tables.metadata.set_state(&state);
        self.changes.account_state = Some(state);
    }

    pub fn become_master_client(&mut self, id: i64) {
        if self.tables.metadata.master_client_id() != id {
            self.tables.metadata.set_master_client_id(id);
            self.changes.master_client = Some(id);
        }
    }

    pub fn set_chat_state(&mut self, peer: PeerId, state: &[u8]) {
        self.tables.chat_states.set(&peer_key(peer), Some(state));
        self.changes.chat_states.insert(peer);
    }

    pub fn set_notice(&mut self, key: Key, value: Option<Vec<u8>>) {
        if self.tables.notices.get(&key) != value {
            self.tables.notices.set(key, value, &mut self.changes.notices);
        }
    }

    pub fn clear_notices(&mut self) {
        self.tables.notices.clear();
    }

    pub fn set_keychain_entry(&mut self, key: &str, value: Option<&[u8]>) {
        self.tables.keychain.set(&Key::from(key.as_bytes().to_vec()), value);
    }
}

impl Tables {
    pub fn chat_state(&self, peer: PeerId) -> Option<Vec<u8>> {
        self.chat_states.get(&peer_key(peer))
    }

    pub fn keychain_entry(&self, key: &str) -> Option<Vec<u8>> {
        self.keychain.get(&Key::from(key.as_bytes().to_vec()))
    }
}

pub struct ChatStateView {
    peer: PeerId,
    state: Option<Vec<u8>>,
}

impl ChatStateView {
    pub fn new(tables: &Tables, peer: PeerId) -> Self {
        Self { peer, state: tables.chat_state(peer) }
    }

    pub fn state(&self) -> Option<&[u8]> {
        self.state.as_deref()
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_affected = changes.chat_states.contains(&self.peer);
        if is_affected {
            self.state = tables.chat_state(self.peer);
        }
        is_affected
    }
}

pub struct AccountStateView {
    state: Option<Vec<u8>>,
}

impl AccountStateView {
    pub fn new(tables: &Tables) -> Self {
        Self { state: tables.metadata.state() }
    }

    pub fn state(&self) -> Option<&[u8]> {
        self.state.as_deref()
    }

    pub fn replay(&mut self, changes: &Changes) -> bool {
        if changes.account_state.is_some() {
            self.state.clone_from(&changes.account_state);
        }
        changes.account_state.is_some()
    }
}

pub struct MasterClientView {
    id: i64,
}

impl MasterClientView {
    pub fn new(tables: &Tables) -> Self {
        Self { id: tables.metadata.master_client_id() }
    }

    pub fn id(&self) -> i64 {
        self.id
    }
}

impl View for MasterClientView {
    fn replay(&mut self, _tables: &Tables, changes: &Changes) -> bool {
        changes.master_client.is_some_and(|id| assign(&mut self.id, id))
    }

    fn refresh(&mut self, tables: &Tables) -> bool {
        assign(&mut self.id, tables.metadata.master_client_id())
    }
}

pub struct NoticeView {
    key: Key,
    value: Option<Vec<u8>>,
}

impl NoticeView {
    pub fn new(tables: &Tables, key: Key) -> Self {
        Self { value: tables.notices.get(&key), key }
    }

    pub fn value(&self) -> Option<&[u8]> {
        self.value.as_deref()
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_affected = changes.notices.iter().any(|operation| operation.key == self.key);
        if is_affected {
            self.value = tables.notices.get(&self.key);
        }
        is_affected
    }
}

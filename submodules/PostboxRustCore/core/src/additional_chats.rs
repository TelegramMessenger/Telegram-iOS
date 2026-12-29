use std::rc::Rc;

use crate::chat_rows::{ChatRow, ChatRowParts};
use crate::host::Object;
use crate::ids::PeerId;
use crate::key::Key;
use crate::postbox::{Changes, Tables, Transaction};
use crate::value_box::{TableSpec, ValueBox};

const SHORTEST_ITEM: usize = 9;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct AdditionalChat {
    pub peer: PeerId,
    pub includes_empty: bool,
}

pub struct AdditionalChatTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

impl AdditionalChatTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact(id) }
    }

    pub fn all(&self) -> Vec<Object> {
        let mut items = Vec::new();
        self.value_box.scan(self.spec, |_, item| {
            items.extend((item.len() >= SHORTEST_ITEM).then(|| item.to_vec()));
            true
        });
        items
    }

    pub fn replace(&self, items: &[Object]) -> bool {
        if self.all() == items {
            return false;
        }
        self.value_box.remove_range(self.spec, &Key::new().with_i32(0), &Key::new().with_i32(i32::MAX));
        for (place, item) in (0..).zip(items) {
            self.value_box.set(self.spec, &Key::new().with_i32(place), item);
        }
        true
    }
}

impl Transaction<'_> {
    pub fn replace_additional_chats(&mut self, items: Vec<Object>) {
        if self.tables.additional_chats.replace(&items) {
            self.changes.chats.additional = Some(items);
        }
    }
}

pub struct AdditionalChatsView {
    items: Vec<Object>,
}

impl AdditionalChatsView {
    pub fn new(table: &AdditionalChatTable) -> Self {
        Self { items: table.all() }
    }

    pub fn items(&self) -> &[Object] {
        &self.items
    }

    pub fn replay(&mut self, changes: &Changes) -> bool {
        let Some(items) = &changes.chats.additional else { return false };
        self.items.clone_from(items);
        true
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct AdditionalChatRow {
    pub item: Object,
    pub row: ChatRow,
}

#[derive(Default)]
pub(crate) struct AdditionalChats {
    peers: Vec<PeerId>,
    pub rows: Vec<AdditionalChatRow>,
}

impl AdditionalChats {
    pub fn new(tables: &Tables, parts: &ChatRowParts) -> Self {
        let mut chats = Self::default();
        for item in tables.additional_chats.all() {
            let AdditionalChat { peer, includes_empty } = tables.peers.host().additional_chat(&item);
            chats.peers.push(peer);
            chats.rows.extend(tables.chat_list.standalone(peer, includes_empty).map(|(index, top)| {
                let mut row = tables.render_chat(index, top, parts);
                let identity = tables.peers.peer(peer).map_or(peer, |peer| peer.identity());
                row.is_contact = tables.peers.is_contact(identity);
                AdditionalChatRow { item, row }
            }));
        }
        chats
    }

    pub fn is_affected_by(&self, changes: &Changes) -> bool {
        let is_changed = |peer: &PeerId| {
            changes.messages.operations.contains_key(peer)
                || changes.peers.peers.contains_key(peer)
                || changes.chats.inclusions.contains_key(peer)
        };
        changes.chats.additional.is_some() || self.peers.iter().any(is_changed)
    }
}

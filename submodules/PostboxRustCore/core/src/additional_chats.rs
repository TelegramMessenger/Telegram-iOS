use std::rc::Rc;

use crate::host::Object;
use crate::key::Key;
use crate::postbox::{Changes, Transaction};
use crate::value_box::{TableSpec, ValueBox};

const SHORTEST_ITEM: usize = 9;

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

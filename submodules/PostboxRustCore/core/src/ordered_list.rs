use std::collections::BTreeMap;
use std::rc::Rc;

use crate::key::{Key, KeyBytes};
use crate::value_box::{TableSpec, ValueBox};

const INDEX_TO_ID: u8 = 0;
const ID_TO_INDEX: u8 = 1;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct OrderedEntry {
    pub id: Vec<u8>,
    pub contents: Vec<u8>,
}

pub enum OrderedOperation {
    Replace(Vec<OrderedEntry>),
    MoveToFront(OrderedEntry, Option<usize>),
    Remove(Vec<u8>),
    Update(OrderedEntry),
}

pub type OrderedOperations = BTreeMap<i32, Vec<OrderedOperation>>;

pub struct OrderedListTable {
    value_box: Rc<ValueBox>,
    order: TableSpec,
    contents: TableSpec,
}

fn position_key(collection: i32, index: u32) -> Key {
    Key::new().with_u8(INDEX_TO_ID).with_i32(collection).with_u32(index)
}

fn id_key(collection: i32, id: &[u8]) -> Key {
    Key::new().with_u8(ID_TO_INDEX).with_i32(collection).with_bytes(id)
}

fn contents_key(collection: i32, id: &[u8]) -> Key {
    Key::new().with_i32(collection).with_bytes(id)
}

impl OrderedListTable {
    pub fn new(value_box: Rc<ValueBox>, order: i32, contents: i32) -> Self {
        Self { value_box, order: TableSpec::binary(order), contents: TableSpec::binary(contents) }
    }

    fn rows(&self, collection: i32) -> Vec<(u32, Vec<u8>)> {
        let mut rows = Vec::new();
        let (start, end) = (position_key(collection, 0).predecessor(), position_key(collection, u32::MAX));
        self.value_box.range(self.order, &start, &end, 0, |key, value| {
            rows.push((key.u32_at(5), value.to_vec()));
            true
        });
        rows
    }

    pub fn ids(&self, collection: i32) -> Vec<Vec<u8>> {
        self.rows(collection).into_iter().map(|(_, id)| id).collect()
    }

    pub fn items(&self, collection: i32) -> Vec<OrderedEntry> {
        self.ids(collection).into_iter().filter_map(|id| self.item(collection, &id)).collect()
    }

    pub fn item(&self, collection: i32, id: &[u8]) -> Option<OrderedEntry> {
        let contents = self.value_box.get(self.contents, &contents_key(collection, id))?;
        Some(OrderedEntry { id: id.to_vec(), contents })
    }

    fn index(&self, collection: i32, id: &[u8]) -> Option<u32> {
        let value = self.value_box.get(self.order, &id_key(collection, id))?;
        Some(u32::from_le_bytes(value.get(..4)?.try_into().ok()?))
    }

    fn place(&self, collection: i32, index: usize, id: &[u8]) {
        let index = index as u32;
        self.value_box.set(self.order, &id_key(collection, id), &index.to_le_bytes());
        self.value_box.set(self.order, &position_key(collection, index), id);
    }

    fn remove_position(&self, collection: i32, index: usize) {
        self.value_box.remove(self.order, &position_key(collection, index as u32), false);
    }

    fn set_contents(&self, collection: i32, entry: &OrderedEntry) {
        self.value_box.set(self.contents, &contents_key(collection, &entry.id), &entry.contents);
    }

    fn remove_id(&self, collection: i32, id: &[u8]) {
        self.value_box.remove(self.order, &id_key(collection, id), false);
        self.value_box.remove(self.contents, &contents_key(collection, id), false);
    }

    pub fn update(&self, collection: i32, entry: OrderedEntry, operations: &mut OrderedOperations) {
        if self.item(collection, &entry.id).is_some() {
            self.set_contents(collection, &entry);
            operations.entry(collection).or_default().push(OrderedOperation::Update(entry));
        }
    }

    pub fn replace(&self, collection: i32, items: Vec<OrderedEntry>, operations: &mut OrderedOperations) {
        for (index, id) in self.rows(collection) {
            self.remove_position(collection, index as usize);
            self.remove_id(collection, &id);
        }
        for (index, entry) in items.iter().enumerate() {
            self.place(collection, index, &entry.id);
            self.set_contents(collection, entry);
        }
        operations.entry(collection).or_default().push(OrderedOperation::Replace(items));
    }

    pub fn move_to_front(
        &self,
        collection: i32,
        entry: OrderedEntry,
        maximum: Option<usize>,
        operations: &mut OrderedOperations,
    ) {
        self.set_contents(collection, &entry);
        if self.index(collection, &entry.id) != Some(0) {
            let mut ids = self.ids(collection);
            let shifted = match ids.iter().position(|id| *id == entry.id) {
                Some(index) => index,
                None => {
                    if maximum.is_some_and(|maximum| ids.len() + 1 > maximum) {
                        if let Some(last) = ids.pop() {
                            self.remove_id(collection, &last);
                            self.remove_position(collection, ids.len());
                        }
                    }
                    ids.len()
                }
            };
            for (index, id) in ids[..shifted].iter().enumerate() {
                self.place(collection, index + 1, id);
            }
            self.place(collection, 0, &entry.id);
        }
        operations.entry(collection).or_default().push(OrderedOperation::MoveToFront(entry, maximum));
    }

    pub fn remove(&self, collection: i32, id: &[u8], operations: &mut OrderedOperations) {
        let Some(index) = self.index(collection, id) else { return };
        let ids = self.ids(collection);
        self.remove_id(collection, id);
        if ids.is_empty() {
            return;
        }
        self.remove_position(collection, ids.len() - 1);
        for (offset, id) in ids.iter().enumerate().skip(index as usize + 1) {
            self.place(collection, offset - 1, id);
        }
        operations.entry(collection).or_default().push(OrderedOperation::Remove(id.to_vec()));
    }
}

pub struct OrderedListView {
    collection: i32,
    items: Vec<OrderedEntry>,
}

impl OrderedListView {
    pub fn new(table: &OrderedListTable, collection: i32) -> Self {
        Self { collection, items: table.items(collection) }
    }

    pub fn items(&self) -> &[OrderedEntry] {
        &self.items
    }

    pub fn replay(&mut self, operations: &OrderedOperations) -> bool {
        let mut updated = false;
        for operation in operations.get(&self.collection).into_iter().flatten() {
            let position = |id: &[u8]| self.items.iter().position(|item| item.id == id);
            match operation {
                OrderedOperation::Replace(items) => self.items.clone_from(items),
                OrderedOperation::MoveToFront(entry, maximum) => {
                    let current = position(&entry.id);
                    if let Some(index) = current {
                        self.items.remove(index);
                    }
                    self.items.insert(0, entry.clone());
                    if current.is_none() && maximum.is_some_and(|maximum| self.items.len() > maximum) {
                        self.items.pop();
                    }
                }
                OrderedOperation::Remove(id) => match position(id) {
                    Some(index) => drop(self.items.remove(index)),
                    None => continue,
                },
                OrderedOperation::Update(entry) => match position(&entry.id) {
                    Some(index) => self.items[index] = entry.clone(),
                    None => continue,
                },
            }
            updated = true;
        }
        updated
    }
}

use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet, HashMap};
use std::rc::Rc;

use crate::buffer::Reader;
use crate::host::{Host, Object};
use crate::key::{Key, KeyBytes};
use crate::ordered_list::{OrderedListTable, OrderedListView, OrderedOperations};
use crate::reverse_index::{Reference, ReverseIndexTable};
use crate::value_box::{TableSpec, ValueBox};

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct CollectionId {
    pub namespace: i32,
    pub id: i64,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub struct ItemIndex {
    pub index: i32,
    pub id: i64,
}

impl ItemIndex {
    pub const LOWER: Self = Self { index: 0, id: 0 };
    pub const UPPER: Self = Self { index: i32::MAX, id: i64::MAX };
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Item {
    pub index: ItemIndex,
    pub object: Object,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CollectionInfo {
    pub index: i32,
    pub id: CollectionId,
    pub object: Object,
}

pub enum SearchQuery {
    Exact(Key),
    Matching(Vec<Key>),
    Any(Vec<Key>),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
struct ItemReference {
    collection: CollectionId,
    index: ItemIndex,
}

impl Reference for ItemReference {
    fn read(reader: &mut Reader) -> Option<Self> {
        let collection = CollectionId { namespace: reader.i32()?, id: reader.i64()? };
        Some(Self { collection, index: ItemIndex { index: reader.i32()?, id: reader.i64()? } })
    }

    fn write(&self, buffer: &mut Vec<u8>) {
        buffer.extend_from_slice(&self.collection.namespace.to_le_bytes());
        buffer.extend_from_slice(&self.collection.id.to_le_bytes());
        buffer.extend_from_slice(&self.index.index.to_le_bytes());
        buffer.extend_from_slice(&self.index.id.to_le_bytes());
    }
}

#[derive(Default)]
pub struct CollectionChanges {
    pub infos: BTreeSet<i32>,
    pub items: BTreeSet<CollectionId>,
}

pub struct CollectionTables {
    value_box: Rc<ValueBox>,
    host: Rc<dyn Host>,
    infos: TableSpec,
    items: TableSpec,
    search: ReverseIndexTable<ItemReference>,
    cached_infos: RefCell<HashMap<i32, Vec<CollectionInfo>>>,
}

fn namespace_key(namespace: i32) -> Key {
    Key::new().with_i32(namespace)
}

fn info_key(id: CollectionId, index: i32) -> Key {
    namespace_key(id.namespace).with_i32(index).with_i64(id.id)
}

fn collection_key(id: CollectionId) -> Key {
    namespace_key(id.namespace).with_i64(id.id)
}

fn item_key(id: CollectionId, index: ItemIndex) -> Key {
    collection_key(id).with_i32(index.index).with_i64(index.id)
}

impl CollectionTables {
    pub fn new(value_box: Rc<ValueBox>, host: Rc<dyn Host>, infos: i32, items: i32, search: i32) -> Self {
        Self {
            infos: TableSpec::binary(infos),
            items: TableSpec::binary(items),
            search: ReverseIndexTable::new(value_box.clone(), search),
            cached_infos: RefCell::default(),
            value_box,
            host,
        }
    }

    pub fn infos(&self, namespace: i32) -> Vec<CollectionInfo> {
        if let Some(infos) = self.cached_infos.borrow().get(&namespace) {
            return infos.clone();
        }
        let mut infos = Vec::new();
        let start = namespace_key(namespace);
        self.value_box.range(self.infos, &start, &start.successor(), 0, |key, value| {
            let id = CollectionId { namespace, id: key.i64_at(8) };
            infos.push(CollectionInfo { index: key.i32_at(4), id, object: value.to_vec() });
            true
        });
        self.cached_infos.borrow_mut().insert(namespace, infos.clone());
        infos
    }

    pub fn info(&self, id: CollectionId) -> Option<CollectionInfo> {
        self.infos(id.namespace).into_iter().find(|info| info.id == id)
    }

    fn neighbour(&self, namespaces: &[i32], id: CollectionId, index: i32, higher: bool) -> Option<(CollectionId, i32)> {
        let mut position = namespaces.iter().position(|namespace| *namespace == id.namespace)?;
        let mut from = info_key(id, index);
        loop {
            let namespace = namespaces[position];
            let bound =
                |upper: bool| if upper { namespace_key(namespace).successor() } else { namespace_key(namespace) };
            let mut found = None;
            self.value_box.range_keys(self.infos, &from, &bound(higher), 1, |key| {
                found = Some((CollectionId { namespace, id: key.i64_at(8) }, key.i32_at(4)));
                true
            });
            if found.is_some() {
                return found;
            }
            position = if higher { position + 1 } else { position.checked_sub(1)? };
            let next = namespace_key(*namespaces.get(position)?);
            from = if higher { next } else { next.successor() };
        }
    }

    pub fn replace_infos(&self, namespace: i32, infos: &[(CollectionId, Object)], changes: &mut CollectionChanges) {
        self.cached_infos.borrow_mut().clear();
        let mut keys = Vec::new();
        let start = namespace_key(namespace);
        self.value_box.range_keys(self.infos, &start, &start.successor(), 0, |key| {
            keys.push(Key::from(key));
            true
        });
        for key in keys {
            self.value_box.remove(self.infos, &key, false);
        }
        for (index, (id, object)) in infos.iter().enumerate() {
            self.value_box.set(self.infos, &info_key(*id, index as i32), object);
        }
        changes.infos.insert(namespace);
    }

    fn read_items(&self, start: &Key, end: &Key, limit: i64) -> Vec<Item> {
        let mut items = Vec::new();
        self.value_box.range(self.items, start, end, limit, |key, value| {
            let index = ItemIndex { index: key.i32_at(12), id: key.i64_at(16) };
            items.push(Item { index, object: value.to_vec() });
            true
        });
        items
    }

    pub fn items(&self, id: CollectionId) -> Vec<Item> {
        let start = collection_key(id);
        self.read_items(&start, &start.successor(), 0)
    }

    fn lower_items(&self, id: CollectionId, index: ItemIndex, count: usize) -> Vec<Item> {
        self.read_items(&item_key(id, index), &collection_key(id), count as i64)
    }

    fn higher_items(&self, id: CollectionId, index: ItemIndex, count: usize) -> Vec<Item> {
        self.read_items(&item_key(id, index), &collection_key(id).successor(), count as i64)
    }

    pub fn first_item(&self, id: CollectionId) -> Option<Item> {
        self.higher_items(id, ItemIndex::LOWER, 1).pop()
    }

    pub fn item_count(&self, id: CollectionId) -> i32 {
        let start = collection_key(id);
        self.read_items(&start.successor(), &start, 1).first().map_or(0, |item| item.index.index + 1)
    }

    pub fn replace_items(&self, id: CollectionId, items: &[Item], changes: &mut CollectionChanges) {
        let updated: BTreeMap<ItemIndex, &Object> = items.iter().map(|item| (item.index, &item.object)).collect();
        let namespace = Some(id.namespace);
        let mut current = BTreeSet::new();
        for item in self.items(id) {
            current.insert(item.index);
            if !updated.contains_key(&item.index) {
                self.value_box.remove(self.items, &item_key(id, item.index), false);
                let reference = ItemReference { collection: id, index: item.index };
                self.search.remove(namespace, reference, &self.host.collection_item_index_keys(&item.object));
            }
        }
        for (index, object) in updated {
            if !current.contains(&index) {
                self.value_box.set(self.items, &item_key(id, index), object);
                let reference = ItemReference { collection: id, index };
                self.search.add(namespace, reference, &self.host.collection_item_index_keys(object));
            }
        }
        changes.items.insert(id);
    }

    pub fn replace(
        &self,
        namespace: i32,
        collections: &[(CollectionId, Object, Vec<Item>)],
        changes: &mut CollectionChanges,
    ) {
        for (id, _, items) in collections {
            self.replace_items(*id, items, changes);
        }
        let infos: Vec<_> = collections.iter().map(|(id, info, _)| (*id, info.clone())).collect();
        self.replace_infos(namespace, &infos, changes);
    }

    pub fn remove(&self, id: CollectionId, changes: &mut CollectionChanges) {
        let mut infos: Vec<_> = self.infos(id.namespace).into_iter().map(|info| (info.id, info.object)).collect();
        if let Some(index) = infos.iter().position(|(other, _)| *other == id) {
            infos.remove(index);
            self.replace_infos(id.namespace, &infos, changes);
        }
        self.replace_items(id, &[], changes);
    }

    pub fn search(&self, namespace: i32, query: &SearchQuery) -> Vec<Item> {
        let references: BTreeSet<ItemReference> = match query {
            SearchQuery::Exact(token) => self.search.exact(Some(namespace), token).into_iter().collect(),
            SearchQuery::Matching(tokens) => self.search.matching(Some(namespace), tokens, false),
            SearchQuery::Any(tokens) => self.search.matching(Some(namespace), tokens, true),
        };
        let order: HashMap<CollectionId, usize> =
            self.infos(namespace).into_iter().enumerate().map(|(position, info)| (info.id, position)).collect();
        let mut references: Vec<ItemReference> = references.into_iter().collect();
        references.sort_by_key(|reference| order.get(&reference.collection).copied().unwrap_or(usize::MAX));
        references
            .into_iter()
            .filter_map(|ItemReference { collection, index }| {
                let object = self.value_box.get(self.items, &item_key(collection, index))?;
                Some(Item { index, object })
            })
            .collect()
    }

    pub fn clear_memory_cache(&self) {
        self.cached_infos.borrow_mut().clear();
    }

    pub fn before_commit(&self) {
        self.search.before_commit();
    }
}

pub struct CollectionInfoView {
    id: CollectionId,
    info: Option<Object>,
}

impl CollectionInfoView {
    pub fn new(tables: &CollectionTables, id: CollectionId) -> Self {
        Self { id, info: tables.info(id).map(|info| info.object) }
    }

    pub fn info(&self) -> Option<&[u8]> {
        self.info.as_deref()
    }

    pub fn replay(&mut self, tables: &CollectionTables, changes: &CollectionChanges) -> bool {
        let updated = changes.infos.contains(&self.id.namespace);
        if updated {
            *self = Self::new(tables, self.id);
        }
        updated
    }
}

pub struct CollectionInfoEntry {
    pub id: CollectionId,
    pub info: Object,
    pub count: i32,
    pub first_item: Option<Item>,
}

pub struct CollectionInfosView {
    namespaces: Vec<i32>,
    entries: BTreeMap<i32, Vec<CollectionInfoEntry>>,
}

impl CollectionInfosView {
    pub fn new(tables: &CollectionTables, namespaces: Vec<i32>) -> Self {
        let load = |namespace: &i32| {
            let entries = tables.infos(*namespace).into_iter().map(|info| CollectionInfoEntry {
                id: info.id,
                info: info.object,
                count: tables.item_count(info.id),
                first_item: tables.first_item(info.id),
            });
            (*namespace, entries.collect())
        };
        Self { entries: namespaces.iter().map(load).collect(), namespaces }
    }

    pub fn entries(&self, namespace: i32) -> &[CollectionInfoEntry] {
        self.entries.get(&namespace).map_or(&[], Vec::as_slice)
    }

    pub fn replay(&mut self, tables: &CollectionTables, changes: &CollectionChanges) -> bool {
        if !changes.infos.is_empty() {
            *self = Self::new(tables, std::mem::take(&mut self.namespaces));
            return true;
        }
        let mut updated = false;
        for entry in self.entries.values_mut().flatten().filter(|entry| changes.items.contains(&entry.id)) {
            entry.count = tables.item_count(entry.id);
            entry.first_item = tables.first_item(entry.id);
            updated = true;
        }
        updated
    }
}

pub struct CollectionIdsView {
    ids: BTreeMap<i32, BTreeSet<CollectionId>>,
}

fn collection_ids(tables: &CollectionTables, namespace: i32) -> BTreeSet<CollectionId> {
    tables.infos(namespace).into_iter().map(|info| info.id).collect()
}

impl CollectionIdsView {
    pub fn new(tables: &CollectionTables, namespaces: &[i32]) -> Self {
        Self { ids: namespaces.iter().map(|namespace| (*namespace, collection_ids(tables, *namespace))).collect() }
    }

    pub fn ids(&self, namespace: i32) -> impl Iterator<Item = CollectionId> + '_ {
        self.ids.get(&namespace).into_iter().flatten().copied()
    }

    pub fn replay(&mut self, tables: &CollectionTables, changes: &CollectionChanges) -> bool {
        let mut updated = false;
        for (namespace, ids) in &mut self.ids {
            if changes.infos.contains(namespace) {
                *ids = collection_ids(tables, *namespace);
                updated = true;
            }
        }
        updated
    }
}

#[derive(Debug, Clone, Copy)]
pub struct WindowAnchor {
    pub collection: CollectionId,
    pub item: ItemIndex,
}

#[derive(Debug, Clone)]
pub struct WindowEntry {
    pub collection_index: i32,
    pub collection: CollectionId,
    pub item: Item,
}

pub struct CollectionsView {
    ordered: Vec<OrderedListView>,
    namespaces: Vec<i32>,
    anchor: Option<WindowAnchor>,
    count: usize,
    pub infos: Vec<(CollectionInfo, Option<Item>)>,
    pub entries: Vec<WindowEntry>,
    pub lower: Option<WindowEntry>,
    pub higher: Option<WindowEntry>,
}

struct Cursor {
    collection: CollectionId,
    collection_index: i32,
    item: ItemIndex,
}

impl CollectionsView {
    pub fn new(
        ordered: &OrderedListTable,
        tables: &CollectionTables,
        lists: &[i32],
        namespaces: Vec<i32>,
        anchor: Option<WindowAnchor>,
        count: usize,
    ) -> Self {
        let ordered = lists.iter().map(|list| OrderedListView::new(ordered, *list)).collect();
        let mut view = Self {
            ordered,
            namespaces,
            anchor,
            count,
            infos: Vec::new(),
            entries: Vec::new(),
            lower: None,
            higher: None,
        };
        view.reload(tables);
        view
    }

    pub fn ordered(&self) -> &[OrderedListView] {
        &self.ordered
    }

    fn fetch(&self, tables: &CollectionTables, mut cursor: Cursor, count: usize, higher: bool) -> Vec<WindowEntry> {
        let mut entries = Vec::new();
        while entries.len() < count {
            let remaining = count - entries.len();
            let items = if higher {
                tables.higher_items(cursor.collection, cursor.item, remaining)
            } else {
                tables.lower_items(cursor.collection, cursor.item, remaining)
            };
            entries.extend(items.into_iter().map(|item| WindowEntry {
                collection_index: cursor.collection_index,
                collection: cursor.collection,
                item,
            }));
            if entries.len() >= count {
                break;
            }
            let next = tables.neighbour(&self.namespaces, cursor.collection, cursor.collection_index, higher);
            let Some((collection, collection_index)) = next else { break };
            let item = if higher { ItemIndex::LOWER } else { ItemIndex::UPPER };
            cursor = Cursor { collection, collection_index, item };
        }
        entries
    }

    fn reload(&mut self, tables: &CollectionTables) {
        self.infos = self
            .namespaces
            .iter()
            .flat_map(|namespace| tables.infos(*namespace))
            .map(|info| {
                let item = tables.first_item(info.id);
                (info, item)
            })
            .collect();
        (self.lower, self.higher) = (None, None);
        let selected = self.anchor.and_then(|anchor| tables.info(anchor.collection).map(|info| (anchor, info.index)));
        let (collection, collection_index, item) = match selected {
            Some((anchor, index)) => (anchor.collection, index, anchor.item),
            None => (CollectionId { namespace: self.namespaces[0], id: 0 }, 0, ItemIndex::LOWER),
        };
        let count = self.count;
        let mut lower = self.fetch(tables, Cursor { collection, collection_index, item }, count / 2 + 1, false);
        if lower.len() > count / 2 {
            self.lower = lower.pop();
        }
        let from = ItemIndex { index: item.index, id: (item.id - 1).max(0) };
        let wanted = count - lower.len() + 1;
        let mut upper = self.fetch(tables, Cursor { collection, collection_index, item: from }, wanted, true);
        if upper.len() >= wanted {
            self.higher = upper.pop();
        }
        if let Some(last) = lower.last().filter(|_| lower.len() + upper.len() < count) {
            let cursor =
                Cursor { collection: last.collection, collection_index: last.collection_index, item: last.item.index };
            let mut additional = self.fetch(tables, cursor, count - lower.len() - upper.len() + 1, false);
            if additional.len() > count - lower.len() + upper.len() {
                self.lower = additional.pop();
            }
            lower.extend(additional);
        }
        lower.reverse();
        lower.extend(upper);
        self.entries = lower;
    }

    pub fn replay(
        &mut self,
        tables: &CollectionTables,
        ordered: &OrderedOperations,
        changes: &CollectionChanges,
    ) -> bool {
        let mut updated = false;
        for view in &mut self.ordered {
            updated |= view.replay(ordered);
        }
        let changed = |namespace: &i32| {
            changes.infos.contains(namespace) || changes.items.iter().any(|id| id.namespace == *namespace)
        };
        if self.namespaces.iter().any(changed) {
            self.reload(tables);
            updated = true;
        }
        updated
    }
}

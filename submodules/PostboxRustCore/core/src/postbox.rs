use std::collections::BTreeSet;
use std::rc::Rc;

use crate::collections::{CollectionChanges, CollectionId, CollectionTables, Item};
use crate::host::{Host, Object};
use crate::ids::PeerId;
use crate::item_cache::{CacheEntryId, ItemCacheTable};
use crate::key::Key;
use crate::metadata::MetadataTable;
use crate::operation_log::{LogEntry, LogEntryUpdate, LogOperation, OperationLogTables};
use crate::ordered_list::{OrderedEntry, OrderedListTable, OrderedOperations};
use crate::preferences::{PreferencesOperation, PreferencesTable};
use crate::stories::{
    PeerStoryState, StoryChanges, StoryGroup, StoryId, StoryItem, StoryStateKey, StoryTableIds, StoryTables,
};
use crate::unordered_list::UnorderedListTable;
use crate::value_box::{OpenFailure, Options, TableSpec, ValueBox};
use crate::view::View;

pub const SCHEMA_VERSION: i32 = 25;

#[derive(Debug, PartialEq, Eq)]
pub enum Error {
    Open(OpenFailure),
    UnsupportedSchema(i32),
    Begin(i32),
    Commit(i32),
}

impl From<OpenFailure> for Error {
    fn from(failure: OpenFailure) -> Self {
        Self::Open(failure)
    }
}

pub struct Tables {
    pub metadata: MetadataTable,
    pub collections: CollectionTables,
    pub item_cache: ItemCacheTable,
    pub preferences: PreferencesTable,
    pub ordered_lists: OrderedListTable,
    pub unordered_lists: UnorderedListTable,
    pub operation_log: OperationLogTables,
    pub stories: StoryTables,
}

impl Tables {
    fn new(value_box: &Rc<ValueBox>, host: Rc<dyn Host>) -> Self {
        let store = || value_box.clone();
        Self {
            metadata: MetadataTable::new(store(), 0),
            collections: CollectionTables::new(store(), host, 21, 22, 36),
            item_cache: ItemCacheTable::new(store(), 25),
            preferences: PreferencesTable::new(store(), TableSpec::binary(35)),
            ordered_lists: OrderedListTable::new(store(), 38, 37),
            unordered_lists: UnorderedListTable::new(store(), 42),
            operation_log: OperationLogTables::new(store(), 29, 30, 31),
            stories: StoryTables::new(
                store(),
                StoryTableIds { states: 65, items: 69, stories: 70, groups: 78, peer_states: 79, top_items: 80 },
            ),
        }
    }

    fn clear_memory_caches(&self) {
        self.collections.clear_memory_cache();
        self.preferences.clear_memory_cache();
    }

    fn before_commit(&self) {
        self.collections.before_commit();
        self.preferences.before_commit();
    }
}

#[derive(Default)]
pub struct Changes {
    pub preferences: Vec<PreferencesOperation>,
    pub ordered_lists: OrderedOperations,
    pub cache_entries: BTreeSet<CacheEntryId>,
    pub collections: CollectionChanges,
    pub operation_log: Vec<LogOperation>,
    pub stories: StoryChanges,
}

impl Changes {
    pub fn is_empty(&self) -> bool {
        self.preferences.is_empty()
            && self.ordered_lists.is_empty()
            && self.cache_entries.is_empty()
            && self.collections.infos.is_empty()
            && self.collections.items.is_empty()
            && self.operation_log.is_empty()
            && self.stories.is_empty()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ViewId(u64);

trait Observed {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool;
    fn notify(&mut self);
}

struct Observer<V, F> {
    view: V,
    notify: F,
}

impl<V: View, F: FnMut(&V)> Observed for Observer<V, F> {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        self.view.replay(tables, changes)
    }

    fn notify(&mut self) {
        (self.notify)(&self.view);
    }
}

type Callback = Box<dyn FnOnce()>;

pub struct Postbox {
    value_box: Rc<ValueBox>,
    tables: Tables,
    views: Vec<(ViewId, Box<dyn Observed>)>,
    next_view: u64,
    transaction_state_version: i64,
    external_commits: i64,
}

pub struct Transaction<'a> {
    tables: &'a Tables,
    changes: Changes,
    after_commit: Vec<Callback>,
    external_commits: i64,
}

impl Postbox {
    pub fn open(base_path: &str, options: Options, host: Rc<dyn Host>) -> Result<Self, Error> {
        let is_temporary = options.is_temporary;
        let value_box = Rc::new(ValueBox::open(&format!("{base_path}/db"), options)?);
        let tables = Tables::new(&value_box, host);
        match tables.metadata.user_version() {
            Some(SCHEMA_VERSION) => {}
            None => tables.metadata.set_user_version(SCHEMA_VERSION),
            Some(version) if version > SCHEMA_VERSION && !is_temporary => {
                value_box.drop_database()?;
                tables.metadata.set_user_version(SCHEMA_VERSION);
            }
            Some(version) => return Err(Error::UnsupportedSchema(version)),
        }
        let transaction_state_version = tables.metadata.transaction_state_version();
        Ok(Self { value_box, tables, views: Vec::new(), next_view: 0, transaction_state_version, external_commits: 0 })
    }

    pub fn clear_memory_caches(&self) {
        self.tables.clear_memory_caches();
    }

    pub fn value_box(&self) -> &Rc<ValueBox> {
        &self.value_box
    }

    pub fn transaction<T>(&mut self, body: impl FnOnce(&mut Transaction) -> T) -> Result<T, Error> {
        self.value_box.begin().map_err(|error| Error::Begin(error.code))?;
        self.after_begin();
        let mut transaction = Transaction {
            tables: &self.tables,
            changes: Changes::default(),
            after_commit: Vec::new(),
            external_commits: self.external_commits,
        };
        let result = body(&mut transaction);
        let Transaction { changes, after_commit, .. } = transaction;
        let updated = self.before_commit(&changes);
        self.value_box.commit().map_err(|error| Error::Commit(error.code))?;
        if let Some(updated) = updated {
            updated.into_iter().for_each(|index| self.views[index].1.notify());
        }
        for callback in after_commit {
            callback();
        }
        Ok(result)
    }

    fn after_begin(&mut self) {
        let version = self.tables.metadata.transaction_state_version();
        if version != self.transaction_state_version {
            self.value_box.reload_tables();
            self.tables.clear_memory_caches();
            self.transaction_state_version = version;
            self.external_commits += 1;
        }
    }

    fn before_commit(&mut self, changes: &Changes) -> Option<Vec<usize>> {
        let has_changes = !changes.is_empty();
        let mut updated = Vec::new();
        if has_changes {
            for (index, (_, view)) in self.views.iter_mut().enumerate() {
                if view.replay(&self.tables, changes) {
                    updated.push(index);
                }
            }
            self.transaction_state_version = self.tables.metadata.increment_transaction_state_version();
        }
        self.tables.before_commit();
        has_changes.then_some(updated)
    }

    pub fn read<T>(&mut self, body: impl FnOnce(&Tables) -> T) -> Result<T, Error> {
        self.transaction(|transaction| body(transaction.tables))
    }

    pub fn watch<V: View>(
        &mut self,
        view: impl FnOnce(&Tables) -> V,
        mut notify: impl FnMut(&V) + 'static,
    ) -> Result<ViewId, Error> {
        let view = self.read(view)?;
        notify(&view);
        self.next_view += 1;
        let id = ViewId(self.next_view);
        self.views.push((id, Box::new(Observer { view, notify })));
        Ok(id)
    }

    pub fn unwatch(&mut self, id: ViewId) {
        self.views.retain(|(other, _)| *other != id);
    }
}

impl Transaction<'_> {
    pub fn tables(&self) -> &Tables {
        self.tables
    }

    pub fn external_commits(&self) -> i64 {
        self.external_commits
    }

    pub fn after_commit(&mut self, callback: impl FnOnce() + 'static) {
        self.after_commit.push(Box::new(callback));
    }

    pub fn preferences_entry(&self, key: &Key) -> Option<Vec<u8>> {
        self.tables.preferences.get(key)
    }

    pub fn set_preferences_entry(&mut self, key: Key, value: Option<Vec<u8>>) {
        self.tables.preferences.set(key, value, &mut self.changes.preferences);
    }

    pub fn update_preferences_entry(&mut self, key: Key, update: impl FnOnce(Option<Vec<u8>>) -> Option<Vec<u8>>) {
        let value = update(self.preferences_entry(&key));
        self.set_preferences_entry(key, value);
    }

    pub fn replace_ordered_list(&mut self, list: i32, items: Vec<OrderedEntry>) {
        self.tables.ordered_lists.replace(list, items, &mut self.changes.ordered_lists);
    }

    pub fn move_to_ordered_list_front(&mut self, list: i32, entry: OrderedEntry, maximum: Option<usize>) {
        self.tables.ordered_lists.move_to_front(list, entry, maximum, &mut self.changes.ordered_lists);
    }

    pub fn update_ordered_list_item(&mut self, list: i32, entry: OrderedEntry) {
        self.tables.ordered_lists.update(list, entry, &mut self.changes.ordered_lists);
    }

    pub fn remove_ordered_list_item(&mut self, list: i32, id: &[u8]) {
        self.tables.ordered_lists.remove(list, id, &mut self.changes.ordered_lists);
    }

    pub fn put_cache_entry(&mut self, id: CacheEntryId, value: &[u8]) {
        self.tables.item_cache.put(&id, value);
        self.changes.cache_entries.insert(id);
    }

    pub fn remove_cache_entry(&mut self, id: CacheEntryId) {
        self.tables.item_cache.remove(&id);
        self.changes.cache_entries.insert(id);
    }

    pub fn clear_cache_collection(&mut self, collection: i8) {
        self.tables.item_cache.remove_all(collection);
    }

    pub fn replace_collections(&mut self, namespace: i32, collections: &[(CollectionId, Object, Vec<Item>)]) {
        self.tables.collections.replace(namespace, collections, &mut self.changes.collections);
    }

    pub fn replace_collection_infos(&mut self, namespace: i32, infos: &[(CollectionId, Object)]) {
        self.tables.collections.replace_infos(namespace, infos, &mut self.changes.collections);
    }

    pub fn replace_collection_items(&mut self, id: CollectionId, items: &[Item]) {
        self.tables.collections.replace_items(id, items, &mut self.changes.collections);
    }

    pub fn remove_collection(&mut self, id: CollectionId) {
        self.tables.collections.remove(id, &mut self.changes.collections);
    }

    pub fn reset_log(&mut self, peer: PeerId, tag: u8, next: i32) {
        self.tables.operation_log.reset(peer, tag, next);
    }

    pub fn add_log_entry(&mut self, peer: PeerId, tag: u8, local_index: Option<i32>, merged: bool, contents: Object) {
        let operations = &mut self.changes.operation_log;
        self.tables.operation_log.add(peer, tag, local_index, merged, contents, operations);
    }

    pub fn update_log_entry(
        &mut self,
        peer: PeerId,
        tag: u8,
        local_index: i32,
        update: impl FnOnce(Option<&LogEntry>) -> LogEntryUpdate,
    ) {
        self.tables.operation_log.update(peer, tag, local_index, update, &mut self.changes.operation_log);
    }

    pub fn remove_log_entry(&mut self, peer: PeerId, tag: u8, local_index: i32) -> bool {
        self.tables.operation_log.remove(peer, tag, local_index, &mut self.changes.operation_log)
    }

    pub fn remove_log_entries_up_to(&mut self, peer: PeerId, tag: u8, maximum: i32) {
        self.tables.operation_log.remove_up_to(peer, tag, maximum, &mut self.changes.operation_log);
    }

    pub fn set_story_state(&mut self, key: StoryStateKey, value: Option<&[u8]>) {
        self.tables.stories.set_state(key, value, &mut self.changes.stories);
    }

    pub fn replace_story_group(&mut self, group: StoryGroup, state: Option<&[u8]>, peers: &[PeerId]) {
        self.tables.stories.replace_group(group, state, peers, &mut self.changes.stories);
    }

    pub fn set_peer_story_state(&mut self, peer: PeerId, state: Option<&PeerStoryState>) {
        self.tables.stories.set_peer_state(peer, state, &mut self.changes.stories);
    }

    pub fn replace_story_items(&mut self, peer: PeerId, items: &[StoryItem]) {
        self.tables.stories.replace_items(peer, items, &mut self.changes.stories);
    }

    pub fn set_story(&mut self, id: StoryId, value: &[u8]) {
        self.tables.stories.set_story(id, value, &mut self.changes.stories);
    }

    pub fn set_inexact_top_story(&mut self, peer: PeerId, id: i32, has_live_items: bool) {
        self.tables.stories.set_inexact_top_item(peer, id, has_live_items);
    }

    pub fn clear_inexact_top_story(&mut self, peer: PeerId) {
        self.tables.stories.clear_inexact_top_item(peer);
    }
}

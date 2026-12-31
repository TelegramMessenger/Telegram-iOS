use std::collections::BTreeSet;
use std::fs;
use std::io;
use std::path::Path;
use std::rc::Rc;

use crate::additional_chats::AdditionalChatTable;
use crate::chat_list::{ChatChanges, ChatListTables};
use crate::collections::{CollectionChanges, CollectionId, CollectionTables, Item};
use crate::contact_imports::ContactImportTable;
use crate::entry_table::EntryTable;
use crate::history::{HistoryTables, MessageChanges};
use crate::host::{Host, Object};
use crate::ids::PeerId;
use crate::interface_states::InterfaceStateTables;
use crate::item_cache::{CacheEntryId, ItemCacheTable};
use crate::key::Key;
use crate::message_actions::MessageAction;
use crate::metadata::{MediaEncryptionKey, MetadataTable};
use crate::notification_settings::NotificationTableIds;
use crate::operation_log::{LogChanges, LogEntry, LogEntryUpdate, OperationLogTables};
use crate::ordered_list::{OrderedEntry, OrderedListTable, OrderedOperations};
use crate::peers::{PeerChanges, PeerTableIds, PeerTables};
use crate::preferences::{PreferencesOperation, PreferencesTable};
use crate::reencryption::OpenObserver;
use crate::schema_upgrades::{self, OLDEST_VERSION};
use crate::seed::Seed;
use crate::stories::{
    PeerStoryState, StoryChanges, StoryGroup, StoryId, StoryItem, StoryStateKey, StoryTableIds, StoryTables,
};
use crate::threads::{ThreadChanges, ThreadTableIds, ThreadTables};
use crate::typing_drafts::{DraftPlace, TypingDrafts};
use crate::unordered_list::UnorderedListTable;
use crate::unread_counters::{UnreadChanges, UnreadTables};
use crate::value_box::{OpenFailure, Options, TableSpec, ValueBox};
use crate::view::View;
use crate::wanted_holes::WantedHoles;

pub const SCHEMA_VERSION: i32 = 25;

const UNREAD_REINDEX_VERSION: i32 = 2;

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
    pub peers: PeerTables,
    pub chat_states: EntryTable,
    pub notices: PreferencesTable,
    pub keychain: EntryTable,
    pub contact_imports: ContactImportTable,
    pub history: HistoryTables,
    pub threads: ThreadTables,
    pub interface_states: InterfaceStateTables,
    pub chat_list: ChatListTables,
    pub additional_chats: AdditionalChatTable,
    pub typing_drafts: TypingDrafts,
    pub unread: UnreadTables,
}

impl Tables {
    fn new(value_box: &Rc<ValueBox>, host: Rc<dyn Host>, seed: Seed) -> Self {
        let seed = Rc::new(seed);
        let store = || value_box.clone();
        let history = HistoryTables::new(value_box, host.clone(), seed.clone());
        Self {
            metadata: MetadataTable::new(store(), 0),
            collections: CollectionTables::new(store(), host.clone(), 21, 22, 36),
            item_cache: ItemCacheTable::new(store(), 25),
            preferences: PreferencesTable::new(store(), TableSpec::binary(35)),
            ordered_lists: OrderedListTable::new(store(), 38, 37),
            unordered_lists: UnorderedListTable::new(store(), 42),
            operation_log: OperationLogTables::new(store(), 29, 30, 31),
            stories: StoryTables::new(
                store(),
                StoryTableIds { states: 65, items: 69, stories: 70, groups: 78, peer_states: 79, top_items: 80 },
            ),
            peers: PeerTables::new(
                value_box,
                host.clone(),
                PeerTableIds {
                    peers: 2,
                    contacts: 16,
                    cached_data: 18,
                    presences: 20,
                    name_tokens: 26,
                    names: 27,
                    associations: 40,
                    timeouts: 64,
                    notifications: NotificationTableIds { settings: 19, pending: 48, timestamps: 60, schedule: 61 },
                },
            ),
            chat_states: EntryTable::new(store(), TableSpec::int64(13)),
            notices: PreferencesTable::new(store(), TableSpec::compact(43)),
            keychain: EntryTable::new(store(), TableSpec::binary(1)),
            contact_imports: ContactImportTable::new(store(), 54),
            threads: ThreadTables::new(
                store(),
                host,
                seed.clone(),
                ThreadTableIds { indices: 72, items: 73, summaries: 75, pinned: 76, list_states: 77 },
            ),
            interface_states: InterfaceStateTables::new(store(), 67, 68),
            chat_list: ChatListTables::new(store(), history.metadata.clone(), seed, 8, 9),
            additional_chats: AdditionalChatTable::new(store(), 55),
            typing_drafts: TypingDrafts::default(),
            unread: UnreadTables::new(store(), history.metadata.clone(), 58, 59),
            history,
        }
    }

    pub fn topics_preference(&self) -> Option<Vec<u8>> {
        self.preferences.get(&self.history.seed.topics_preference)
    }

    fn clear_memory_caches(&self) {
        self.collections.clear_memory_cache();
        self.preferences.clear_memory_cache();
        self.notices.clear_memory_cache();
        self.peers.clear_memory_cache();
        self.history.clear_memory_cache();
    }

    fn before_commit(&self) {
        self.collections.before_commit();
        self.preferences.before_commit();
        self.notices.before_commit();
        self.peers.before_commit();
        self.history.before_commit();
        self.threads.before_commit();
    }
}

#[derive(Default)]
pub struct Changes {
    pub preferences: Vec<PreferencesOperation>,
    pub ordered_lists: OrderedOperations,
    pub cache_entries: BTreeSet<CacheEntryId>,
    pub collections: CollectionChanges,
    pub operation_log: LogChanges,
    pub stories: StoryChanges,
    pub peers: PeerChanges,
    pub account_state: Option<Vec<u8>>,
    pub master_client: Option<i64>,
    pub chat_states: BTreeSet<PeerId>,
    pub notices: Vec<PreferencesOperation>,
    pub messages: MessageChanges,
    pub threads: ThreadChanges,
    pub interface_states: BTreeSet<PeerId>,
    pub typing_drafts: BTreeSet<DraftPlace>,
    pub chats: ChatChanges,
    pub unread: UnreadChanges,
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
            && self.peers.is_empty()
            && self.account_state.is_none()
            && self.master_client.is_none()
            && self.chat_states.is_empty()
            && self.notices.is_empty()
            && self.messages.is_empty()
            && self.threads.is_empty()
            && self.interface_states.is_empty()
            && self.typing_drafts.is_empty()
            && self.chats.is_empty()
            && self.unread.is_empty()
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ViewId(u64);

trait Observed {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool;
    fn refresh(&mut self, tables: &Tables) -> bool;
    fn notify(&mut self);
    fn add_wanted_holes(&self, holes: &mut WantedHoles);
}

struct Observer<V, F> {
    view: V,
    notify: F,
}

impl<V: View, F: FnMut(&V)> Observed for Observer<V, F> {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        self.view.replay(tables, changes)
    }

    fn refresh(&mut self, tables: &Tables) -> bool {
        self.view.refresh(tables)
    }

    fn notify(&mut self) {
        (self.notify)(&self.view);
    }

    fn add_wanted_holes(&self, holes: &mut WantedHoles) {
        self.view.add_wanted_holes(holes);
    }
}

type Callback = Box<dyn FnOnce()>;
type HoleWatch = Box<dyn FnMut(&WantedHoles)>;

const UNKNOWN_STATE_VERSION: i64 = -1;

pub struct Postbox {
    value_box: Rc<ValueBox>,
    tables: Tables,
    views: Vec<(ViewId, Box<dyn Observed>)>,
    hole_watches: Vec<(ViewId, HoleWatch)>,
    pub(crate) message_actions: Vec<MessageAction>,
    next_view: u64,
    transaction_state_version: i64,
    external_commits: i64,
}

pub struct Transaction<'a> {
    pub(crate) tables: &'a Tables,
    pub(crate) changes: Changes,
    pub(crate) message_actions: &'a [MessageAction],
    after_commit: Vec<Callback>,
    external_commits: i64,
}

fn database_folder(base_path: &str) -> String {
    format!("{base_path}/db")
}

pub fn copy_database(base_path: &str, target_path: &str) -> io::Result<()> {
    let target = database_folder(target_path);
    fs::create_dir_all(&target)?;
    for file in fs::read_dir(database_folder(base_path))? {
        let file = file?;
        fs::copy(file.path(), Path::new(&target).join(file.file_name()))?;
    }
    Ok(())
}

fn bring_up_to_date(
    value_box: &Rc<ValueBox>,
    metadata: &MetadataTable,
    host: &dyn Host,
    observer: &mut dyn OpenObserver,
) -> Result<(), Error> {
    let Options { is_temporary, is_read_only, .. } = *value_box.options();
    loop {
        let version = metadata.user_version();
        match version {
            Some(SCHEMA_VERSION) => return Ok(()),
            None if !is_read_only => {
                metadata.set_user_version(SCHEMA_VERSION);
                return Ok(());
            }
            _ if is_temporary || is_read_only => return Err(Error::UnsupportedSchema(version.unwrap_or_default())),
            Some(version) if (OLDEST_VERSION..SCHEMA_VERSION).contains(&version) => {
                value_box.begin().map_err(|error| Error::Begin(error.code))?;
                if metadata.user_version() == Some(version) {
                    schema_upgrades::upgrade(value_box, host, version, &mut |progress| observer.progress(progress));
                }
                value_box.commit().map_err(|error| Error::Commit(error.code))?;
            }
            _ => value_box.drop_database()?,
        }
    }
}

impl Postbox {
    pub fn open(base_path: &str, options: Options, host: Rc<dyn Host>, seed: Seed) -> Result<Self, Error> {
        Self::open_observed(base_path, options, host, seed, &mut ())
    }

    pub fn open_observed(
        base_path: &str,
        options: Options,
        host: Rc<dyn Host>,
        seed: Seed,
        observer: &mut dyn OpenObserver,
    ) -> Result<Self, Error> {
        let value_box = Rc::new(ValueBox::open_observed(&database_folder(base_path), options, observer)?);
        let tables = Tables::new(&value_box, host.clone(), seed);
        bring_up_to_date(&value_box, &tables.metadata, &*host, observer)?;
        let transaction_state_version = tables.metadata.transaction_state_version();
        Ok(Self {
            value_box,
            tables,
            views: Vec::new(),
            hole_watches: Vec::new(),
            message_actions: Vec::new(),
            next_view: 0,
            transaction_state_version,
            external_commits: 0,
        })
    }

    pub fn prepare(&mut self, is_main_process: bool, now: i32) -> Result<bool, Error> {
        let Options { is_temporary, use_caches, .. } = *self.value_box.options();
        self.transaction(|transaction| {
            if is_main_process {
                transaction.convert_tagged_counters();
            }
            if is_temporary {
                return false;
            }
            let metadata = &transaction.tables.history.metadata;
            let is_reindexed =
                metadata.unread_reindex_version() == Some(UNREAD_REINDEX_VERSION) && !metadata.needs_unread_reindex();
            metadata.set_unread_reindex_version(UNREAD_REINDEX_VERSION);
            metadata.set_needs_unread_reindex(use_caches || !is_reindexed);
            if use_caches && !is_reindexed {
                transaction.tables.reindex_unread_counters(&mut Changes::default());
                metadata.set_needs_unread_reindex(false);
            }
            transaction.fail_unsent_messages(now);
            use_caches && is_reindexed
        })
    }

    pub fn media_encryption_key(
        &self,
        create: impl FnOnce() -> Option<MediaEncryptionKey>,
    ) -> Option<MediaEncryptionKey> {
        let metadata = &self.tables.metadata;
        if metadata.media_encryption_key().is_none() && !self.value_box.options().is_temporary {
            metadata.set_media_encryption_key(&create()?);
        }
        metadata.media_encryption_key()
    }

    pub fn reindex_unread_counters(&mut self) -> Result<(), Error> {
        self.transaction(|transaction| {
            if transaction.tables.history.metadata.needs_unread_reindex() {
                transaction.reindex_unread_counters();
                transaction.tables.history.metadata.set_needs_unread_reindex(false);
            }
        })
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
            message_actions: &self.message_actions,
            after_commit: Vec::new(),
            external_commits: self.external_commits,
        };
        let result = body(&mut transaction);
        let Transaction { mut changes, after_commit, .. } = transaction;
        let moved = self.tables.commit_chat_list(&mut changes);
        self.tables.history.newest_indexed.replay(&changes.messages.operations);
        self.tables.history.counters.commit(&mut changes.messages.counters);
        self.tables.threads.commit(&self.tables.history.lists, &mut changes.threads);
        self.tables.commit_unread_counters(moved, &mut changes);
        self.tables.peers.update_timeouts(&mut changes.peers);
        if changes.unread.is_reindex_needed {
            self.tables.reindex_unread_counters(&mut changes);
        }
        let updated = self.before_commit(&changes);
        if let Err(error) = self.value_box.commit() {
            self.transaction_state_version = UNKNOWN_STATE_VERSION;
            return Err(Error::Commit(error.code));
        }
        if let Some(updated) = updated {
            updated.into_iter().for_each(|index| self.views[index].1.notify());
            self.notify_hole_watches();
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
            for (_, view) in &mut self.views {
                if view.refresh(&self.tables) {
                    view.notify();
                }
            }
            self.notify_hole_watches();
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
        let id = self.next_id();
        self.views.push((id, Box::new(Observer { view, notify })));
        self.notify_hole_watches();
        Ok(id)
    }

    pub(crate) fn next_id(&mut self) -> ViewId {
        self.next_view += 1;
        ViewId(self.next_view)
    }

    pub fn unwatch(&mut self, id: ViewId) {
        self.hole_watches.retain(|(other, _)| *other != id);
        self.message_actions.retain(|action| action.id != id);
        let Some(place) = self.views.iter().position(|(other, _)| *other == id) else { return };
        let mut unwanted = WantedHoles::default();
        self.views.remove(place).1.add_wanted_holes(&mut unwanted);
        if unwanted.threads.is_empty() {
            self.notify_hole_watches();
        }
    }

    pub fn wanted_holes(&self) -> WantedHoles {
        let mut holes = WantedHoles::default();
        self.views.iter().for_each(|(_, view)| view.add_wanted_holes(&mut holes));
        holes
    }

    pub(crate) fn add_hole_watch(&mut self, watch: impl FnMut(&WantedHoles) + 'static) -> ViewId {
        let id = self.next_id();
        self.hole_watches.push((id, Box::new(watch)));
        id
    }

    fn notify_hole_watches(&mut self) {
        if !self.hole_watches.is_empty() {
            let holes = self.wanted_holes();
            self.hole_watches.iter_mut().for_each(|(_, watch)| watch(&holes));
        }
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
        self.tables.stories.set_inexact_top_item(peer, id, has_live_items, &mut self.changes.stories);
    }

    pub fn clear_inexact_top_story(&mut self, peer: PeerId) {
        self.tables.stories.clear_inexact_top_item(peer, &mut self.changes.stories);
    }

    pub fn update_peer(&mut self, id: PeerId, update: impl FnOnce(Option<&[u8]>) -> Option<Object>) {
        self.tables.peers.update_peer(id, update, &mut self.changes.peers);
    }

    pub fn update_cached_peer_data(&mut self, peer: PeerId, update: impl FnOnce(Option<&[u8]>) -> Option<Object>) {
        self.tables.peers.update_cached_data(peer, update, &mut self.changes.peers);
    }

    pub fn set_presence(&mut self, peer: PeerId, presence: Object) {
        self.tables.peers.set_presence(peer, presence, &mut self.changes.peers);
    }

    pub fn replace_contacts(&mut self, peers: BTreeSet<PeerId>) {
        self.tables.peers.replace_contacts(peers, &mut self.changes.peers);
    }

    pub fn remove_peer_timeout(&mut self, peer: PeerId, timestamp: u32) {
        self.tables.peers.remove_timeout(peer, timestamp);
    }

    pub fn set_remote_contact_count(&mut self, count: i32) {
        self.tables.metadata.set_remote_contact_count(count);
        self.changes.peers.remote_contact_count = Some(count);
    }

    pub fn set_notification_settings(&mut self, peer: PeerId, settings: Object) {
        self.tables.peers.notifications.set_current(peer, settings, &mut self.changes.peers.notifications);
    }

    pub fn set_pending_notification_settings(&mut self, peer: PeerId, settings: Option<Object>) {
        self.tables.peers.notifications.set_pending(peer, settings, &mut self.changes.peers.notifications);
    }

    pub fn reset_notification_settings(&mut self, settings: &Object) {
        self.tables.peers.notifications.reset_all(settings, &mut self.changes.peers.notifications);
    }
}

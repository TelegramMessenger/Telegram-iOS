use std::collections::BTreeSet;

use crate::additional_chats::AdditionalChatsView;
use crate::chat_list::GroupId;
use crate::chat_list_view::ChatListView;
use crate::chat_views::{ChatPlaceView, LatestChatHoleView, LatestMessagesView, ListedChatView};
use crate::collections::{CollectionId, CollectionIdsView, CollectionInfoView, CollectionInfosView, CollectionsView};
use crate::counters::{CounterKey, CounterStatsView};
use crate::entry_table::{AccountStateView, ChatStateView, NoticeView};
use crate::global_tag_view::{GlobalTagKey, GlobalTagView};
use crate::history_view::{HistoryRequest, HistoryView};
use crate::ids::{MessageId, PeerId};
use crate::interest_view::{InterestKey, InterestView};
use crate::interface_states::InterfaceStateView;
use crate::item_cache::{CacheEntryId, CachedItemView};
use crate::key::Key;
use crate::message_ids::{FailedView, UnsentView};
use crate::message_views::{
    DeletedMessagesView, LocalTagView, MessageGroupView, MessageView, MessagesView, TagPresenceView,
};
use crate::operation_log::MergedLogView;
use crate::ordered_list::OrderedListView;
use crate::peer_views::{
    AssociatedPeersView, BasicPeerView, CachedPeerDataView, ContactsView, IsContactView, NotificationSettingsView,
    NotificationTimestampView, PeerTimeoutView, PeerView, PendingNotificationSettingsView, PresencesView,
};
use crate::pending_actions::{PendingActionsSummaryView, PendingActionsView, SummaryKey};
use crate::postbox::{Changes, Tables};
use crate::preferences::{PreferencesSelection, PreferencesView};
use crate::read_states::{ReadSyncView, UnreadStateView};
use crate::stories::{
    StoryExpirationView, StoryGroup, StoryGroupView, StoryId, StoryItemsView, StoryStateSource, StoryStateView,
    StoryStatsView, StoryView,
};
use crate::tag_summaries::TagSummaryKey;
use crate::tag_views::{CustomTagCountsView, InvalidTagSummaries, InvalidTagSummariesView, TagSummaryView};
use crate::thread_views::{SavedChatCountView, ThreadHolesView, ThreadInfoView, ThreadListKind, ThreadListView};
use crate::time_attributes::TimeAttributesView;
use crate::typing_drafts::{DraftPlace, TypedPlacesView, TypingDraftView};
use crate::unread_views::{InvalidSummariesView, UnreadCountsView, UnreadItem};
use crate::wanted_holes::WantedHoles;

pub trait View: 'static {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool;

    fn refresh(&mut self, _tables: &Tables) -> bool {
        false
    }

    fn add_wanted_holes(&self, _holes: &mut WantedHoles) {}
}

pub(crate) fn assign<T: PartialEq>(slot: &mut T, value: T) -> bool {
    let updated = *slot != value;
    *slot = value;
    updated
}

macro_rules! views {
    ($($view:ty: |$tables:ident, $changes:ident| ($($argument:expr),+);)+) => {
        $(impl View for $view {
            fn replay(&mut self, $tables: &Tables, $changes: &Changes) -> bool {
                self.replay($($argument),+)
            }
        })+
    };
}

views! {
    PreferencesView: |_tables, changes| (&changes.preferences);
    CollectionsView: |tables, changes| (&tables.collections, &changes.ordered_lists, &changes.collections);
    OrderedListView: |_tables, changes| (&changes.ordered_lists);
    CachedItemView: |tables, changes| (&tables.item_cache, &changes.cache_entries);
    CollectionInfoView: |tables, changes| (&tables.collections, &changes.collections);
    CollectionInfosView: |tables, changes| (&tables.collections, &changes.collections);
    CollectionIdsView: |tables, changes| (&tables.collections, &changes.collections);
    MergedLogView: |tables, changes| (&tables.operation_log, &changes.operation_log);
    StoryGroupView: |tables, changes| (&tables.stories, &changes.stories);
    StoryStateView: |tables, changes| (&tables.stories, &changes.stories);
    StoryItemsView: |tables, changes| (&tables.stories, &changes.stories);
    StoryView: |tables, changes| (&tables.stories, &changes.stories);
    StoryStatsView: |tables, changes| (&tables.stories, &changes.stories);
    StoryExpirationView: |tables, changes| (&tables.stories, &changes.stories);
    PendingActionsView: |_tables, changes| (&changes.messages.pending_actions.operations);
    PendingActionsSummaryView: |_tables, changes| (&changes.messages.pending_actions.summaries);
    FailedView: |tables, _changes| (&tables.history.failed);
    MessageView: |tables, changes| (tables, changes);
    MessagesView: |tables, changes| (tables, changes);
    MessageGroupView: |tables, changes| (tables, changes);
    DeletedMessagesView: |tables, changes| (tables, changes);
    GlobalTagView: |tables, changes| (tables, changes);
    LocalTagView: |tables, changes| (tables, changes);
    TagPresenceView: |tables, changes| (tables, changes);
    TagSummaryView: |_tables, changes| (changes);
    InvalidTagSummariesView: |tables, changes| (tables, changes);
    CustomTagCountsView: |tables, changes| (tables, changes);
    UnreadStateView: |tables, changes| (tables, changes);
    ThreadInfoView: |tables, changes| (tables, changes);
    ThreadHolesView: |tables, changes| (tables, changes);
    SavedChatCountView: |tables, changes| (tables, changes);
    InterfaceStateView: |tables, changes| (tables, changes);
    LatestChatHoleView: |tables, changes| (tables, changes);
    LatestMessagesView: |tables, changes| (tables, changes);
    ChatPlaceView: |tables, changes| (tables, changes);
    ListedChatView: |tables, changes| (tables, changes);
    AdditionalChatsView: |_tables, changes| (changes);
    UnreadCountsView: |tables, changes| (tables, changes);
    InvalidSummariesView: |_tables, changes| (changes);
    CounterStatsView: |tables, changes| (tables, changes);
    TimeAttributesView: |tables, changes| (&tables.history.time_attributes, &changes.messages.time_attributes);
    AccountStateView: |_tables, changes| (changes);
    ChatStateView: |tables, changes| (tables, changes);
    NoticeView: |tables, changes| (tables, changes);
}

impl View for ChatListView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        self.replay(tables, changes)
    }

    fn refresh(&mut self, tables: &Tables) -> bool {
        self.refresh(tables);
        true
    }

    fn add_wanted_holes(&self, holes: &mut WantedHoles) {
        holes.chats.extend(self.hole());
    }
}

impl View for ThreadListView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        self.replay(tables, changes)
    }

    fn add_wanted_holes(&self, holes: &mut WantedHoles) {
        holes.threads.extend(self.hole());
    }
}

impl View for UnsentView {
    fn replay(&mut self, _tables: &Tables, changes: &Changes) -> bool {
        self.replay(&changes.messages.unsent)
    }

    fn refresh(&mut self, tables: &Tables) -> bool {
        self.refresh(&tables.history.unsent)
    }
}

impl View for ReadSyncView {
    fn replay(&mut self, _tables: &Tables, changes: &Changes) -> bool {
        self.replay(&changes.messages.read_sync)
    }

    fn refresh(&mut self, tables: &Tables) -> bool {
        self.refresh(&tables.history.read_sync, &tables.history.read_states)
    }
}

macro_rules! combined_views {
    ($($name:ident $(($key:ident: $kind:ty))? => $view:ident |$tables:ident| $new:expr;)+) => {
        #[derive(Debug, Clone, PartialEq, Eq)]
        pub enum ViewKey {
            $($name $(($kind))?,)+
        }

        pub enum CombinedPart {
            $($name($view),)+
        }

        impl CombinedPart {
            fn new(tables: &Tables, key: &ViewKey) -> Self {
                match key.clone() {
                    $(ViewKey::$name $(($key))? => {
                        let $tables = tables;
                        Self::$name($new)
                    })+
                }
            }

            fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
                match self {
                    $(Self::$name(view) => View::replay(view, tables, changes),)+
                }
            }

            fn add_wanted_holes(&self, holes: &mut WantedHoles) {
                match self {
                    $(Self::$name(view) => View::add_wanted_holes(view, holes),)+
                }
            }
        }
    };
}

combined_views! {
    Preferences(selection: PreferencesSelection) => PreferencesView
        |tables| PreferencesView::new(&tables.preferences, selection);
    OrderedList(id: i32) => OrderedListView |tables| OrderedListView::new(&tables.ordered_lists, id);
    CachedItem(id: CacheEntryId) => CachedItemView |tables| CachedItemView::new(&tables.item_cache, id);
    CollectionInfo(id: CollectionId) => CollectionInfoView |tables| CollectionInfoView::new(&tables.collections, id);
    CollectionInfos(namespaces: Vec<i32>) => CollectionInfosView
        |tables| CollectionInfosView::new(&tables.collections, namespaces);
    CollectionIds(namespaces: Vec<i32>) => CollectionIdsView
        |tables| CollectionIdsView::new(&tables.collections, &namespaces);
    Messages(ids: BTreeSet<MessageId>) => MessagesView |tables| MessagesView::new(tables, ids);
    MessageGroup(id: MessageId) => MessageGroupView |tables| MessageGroupView::new(tables, id);
    DeletedMessages(peer: PeerId) => DeletedMessagesView |_tables| DeletedMessagesView::new(peer);
    GlobalTag(key: GlobalTagKey) => GlobalTagView |tables| GlobalTagView::new(tables, key);
    LocalTag(tag: u32) => LocalTagView |tables| LocalTagView::new(tables, tag);
    TagPresence(source: (PeerId, u32)) => TagPresenceView |tables| TagPresenceView::new(tables, source.0, source.1);
    TagSummary(key: TagSummaryKey) => TagSummaryView |tables| TagSummaryView::new(tables, key);
    InvalidTagSummaries(source: InvalidTagSummaries) => InvalidTagSummariesView
        |tables| InvalidTagSummariesView::new(tables, source);
    CustomTagCounts(source: (PeerId, Option<i64>, i32)) => CustomTagCountsView
        |tables| CustomTagCountsView::new(tables, source.0, source.1, source.2);
    UnreadState(source: (PeerId, bool)) => UnreadStateView |tables| UnreadStateView::new(tables, source.0, source.1);
    ThreadList(source: (PeerId, ThreadListKind)) => ThreadListView
        |tables| ThreadListView::new(tables, source.0, source.1);
    ThreadInfo(source: (PeerId, i64)) => ThreadInfoView |tables| ThreadInfoView::new(tables, source.0, source.1);
    ThreadHoles(source: (PeerId, i64, i32)) => ThreadHolesView
        |tables| ThreadHolesView::new(tables, source.0, source.1, source.2);
    SavedChatCount(peer: PeerId) => SavedChatCountView |tables| SavedChatCountView::new(tables, peer);
    TypingDraft(place: DraftPlace) => TypingDraftView |tables| TypingDraftView::new(tables, place);
    TypedPlaces => TypedPlacesView |tables| TypedPlacesView::new(tables);
    InterfaceState(peer: PeerId) => InterfaceStateView |tables| InterfaceStateView::new(tables, peer);
    LatestChatHole(group: GroupId) => LatestChatHoleView |tables| LatestChatHoleView::new(tables, group);
    LatestMessages(peers: BTreeSet<PeerId>) => LatestMessagesView |tables| LatestMessagesView::new(tables, peers);
    ChatPlace(peer: PeerId) => ChatPlaceView |tables| ChatPlaceView::new(tables, peer);
    ListedChat(peer: PeerId) => ListedChatView |tables| ListedChatView::new(tables, peer);
    AdditionalChats => AdditionalChatsView |tables| AdditionalChatsView::new(&tables.additional_chats);
    UnreadCounts(items: Vec<UnreadItem>) => UnreadCountsView |tables| UnreadCountsView::new(tables, items);
    InvalidSummaries => InvalidSummariesView |tables| InvalidSummariesView::new(tables);
    CounterStats(keys: BTreeSet<CounterKey>) => CounterStatsView |tables| CounterStatsView::new(tables, keys);
    History(request: Box<HistoryRequest>) => HistoryView |tables| HistoryView::new(tables, *request);
    Interest(key: InterestKey) => InterestView |tables| InterestView::new(tables, key);
    PendingActions(kind: u32) => PendingActionsView |tables| PendingActionsView::new(&tables.history.pending_actions, kind);
    PendingActionsSummary(key: SummaryKey) => PendingActionsSummaryView
        |tables| PendingActionsSummaryView::new(&tables.history.pending_actions, key);
    StoryGroup(group: StoryGroup) => StoryGroupView |tables| StoryGroupView::new(&tables.stories, group);
    StoryState(source: StoryStateSource) => StoryStateView |tables| StoryStateView::new(&tables.stories, source);
    StoryItems(peer: PeerId) => StoryItemsView |tables| StoryItemsView::new(&tables.stories, peer);
    Story(id: StoryId) => StoryView |tables| StoryView::new(&tables.stories, id);
    StoryStats(peers: BTreeSet<PeerId>) => StoryStatsView |tables| StoryStatsView::new(&tables.stories, peers);
    StoryExpiration => StoryExpirationView |tables| StoryExpirationView::new(&tables.stories);
    AssociatedPeers(peers: BTreeSet<PeerId>) => AssociatedPeersView |tables| AssociatedPeersView::new(tables, peers);
    CachedPeerData(source: (PeerId, bool)) => CachedPeerDataView
        |tables| CachedPeerDataView::new(tables, source.0, source.1);
    BasicPeer(peer: PeerId) => BasicPeerView |tables| BasicPeerView::new(tables, peer);
    Peer(peer: PeerId) => PeerView |tables| PeerView::new(tables, peer);
    Contacts(selection: ContactSelection) => ContactsView
        |tables| ContactsView::new(tables, selection.account, selection.includes_presences);
    IsContact(peer: PeerId) => IsContactView |tables| IsContactView::new(tables, peer);
    Presences(peers: BTreeSet<PeerId>) => PresencesView |tables| PresencesView::new(tables, peers);
    NotificationSettings(peers: BTreeSet<PeerId>) => NotificationSettingsView
        |tables| NotificationSettingsView::new(tables, peers);
    PendingNotificationSettings => PendingNotificationSettingsView
        |tables| PendingNotificationSettingsView::new(tables);
    NotificationTimestamp => NotificationTimestampView |tables| NotificationTimestampView::new(tables);
    PeerTimeout => PeerTimeoutView |tables| PeerTimeoutView::new(tables);
    ChatState(peer: PeerId) => ChatStateView |tables| ChatStateView::new(tables, peer);
    Notice(key: Key) => NoticeView |tables| NoticeView::new(tables, key);
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ContactSelection {
    pub account: Option<PeerId>,
    pub includes_presences: bool,
}

pub struct CombinedView {
    parts: Vec<CombinedPart>,
}

impl CombinedView {
    pub fn new(tables: &Tables, keys: &[ViewKey]) -> Self {
        Self { parts: keys.iter().map(|key| CombinedPart::new(tables, key)).collect() }
    }

    pub fn parts(&self) -> &[CombinedPart] {
        &self.parts
    }

    pub fn reset_histories(&mut self, tables: &Tables) -> bool {
        self.parts.iter_mut().fold(false, |updated, part| match part {
            CombinedPart::History(view) => View::refresh(view, tables),
            _ => updated,
        })
    }
}

impl View for CombinedView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        self.parts.iter_mut().fold(false, |updated, part| part.replay(tables, changes) | updated)
    }

    fn add_wanted_holes(&self, holes: &mut WantedHoles) {
        self.parts.iter().for_each(|part| part.add_wanted_holes(holes));
    }
}

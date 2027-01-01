use std::cmp::Reverse;
use std::collections::{BTreeMap, BTreeSet};

use crate::counters::{CounterKey, CounterStats, KINDS};
use crate::history::MessageOperation;
use crate::holes::{HolePlace, ALL_IDS};
use crate::host::{Object, PeerName};
use crate::id_ranges::IdRanges;
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::interface_states::InterfaceState;
use crate::postbox::{Changes, Tables};
use crate::rendered_message::Message;
use crate::threads::{ThreadInfo, ThreadItem, ThreadPosition};
use crate::view::assign;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThreadListKind {
    Topics { counter_kinds: i32 },
    SavedChats,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ThreadRow {
    pub thread: i64,
    pub pin: Option<usize>,
    pub index: MessageIndex,
    pub info: ThreadInfo,
    pub counters: BTreeMap<i32, CounterStats>,
    pub top_message: Option<Message>,
    pub interface_state: Option<InterfaceState>,
    pub peer: Option<Object>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
pub struct ThreadListHole {
    pub peer: PeerId,
    pub below: Option<ThreadPosition>,
}

pub struct ThreadListView {
    chat: PeerId,
    kind: ThreadListKind,
    peer: Option<Object>,
    notification_settings: Option<Object>,
    hole: Option<ThreadListHole>,
    is_loading: bool,
    rows: Vec<ThreadRow>,
}

impl Tables {
    pub fn search_thread_peers(
        &self,
        chat: PeerId,
        query: &str,
        names: &BTreeMap<PeerId, Vec<PeerName>>,
    ) -> Vec<PeerId> {
        let host = &**self.peers.host();
        let items = self.threads.items(chat, 0).into_iter();
        let mut found: Vec<_> = items
            .filter_map(|item| {
                let peer = self.peers.peer(PeerId::from_i64(item.thread))?;
                let matches = match names.get(&peer.id) {
                    Some(names) => names.iter().any(|name| name.matches(host, query)),
                    None => peer.name.matches(host, query),
                };
                matches.then_some((Reverse(item.index), peer.id))
            })
            .collect();
        found.sort();
        found.into_iter().map(|(_, peer)| peer).collect()
    }

    fn thread_counters(&self, chat: PeerId, thread: i64, kinds: i32) -> BTreeMap<i32, CounterStats> {
        let stats = |kind| self.history.counters.stats(&CounterKey { peer: chat, thread: Some(thread), kind });
        let kinds = KINDS.into_iter().filter(|kind| kinds & kind != 0);
        kinds.filter_map(|kind| Some((kind, stats(kind)?))).collect()
    }

    fn thread_rows(&self, chat: PeerId, kind: ThreadListKind) -> Vec<ThreadRow> {
        let pinned = self.threads.pinned(chat);
        let row = |item: ThreadItem| {
            let (counters, peer) = match kind {
                ThreadListKind::Topics { counter_kinds } => {
                    (self.thread_counters(chat, item.thread, counter_kinds), None)
                }
                ThreadListKind::SavedChats => (BTreeMap::new(), self.peers.peers.get(PeerId::from_i64(item.thread))),
            };
            ThreadRow {
                thread: item.thread,
                pin: pinned.iter().position(|thread| *thread == item.thread),
                index: item.index,
                info: item.info,
                counters,
                top_message: self.message(item.index.id),
                interface_state: self.interface_states.get(chat, Some(item.thread)),
                peer,
            }
        };
        let mut rows: Vec<_> = self.threads.items(chat, 0).into_iter().map(row).collect();
        rows.sort_by_key(|row| (row.pin.unwrap_or(usize::MAX), Reverse(row.index)));
        rows
    }
}

impl ThreadListView {
    pub fn new(tables: &Tables, chat: PeerId, kind: ThreadListKind) -> Self {
        let boundary = tables.threads.list_state(chat).and_then(|state| state.valid_boundary);
        let is_complete = boundary.is_some_and(|boundary| boundary.message == *ALL_IDS.start());
        Self {
            chat,
            kind,
            peer: tables.peers.peers.get(chat),
            notification_settings: tables.peers.notifications.effective(chat),
            hole: (!is_complete).then_some(ThreadListHole { peer: chat, below: boundary }),
            is_loading: boundary.is_none(),
            rows: if boundary.is_some() { tables.thread_rows(chat, kind) } else { Vec::new() },
        }
    }

    pub fn peer(&self) -> Option<&Object> {
        self.peer.as_ref()
    }

    pub fn notification_settings(&self) -> Option<&Object> {
        self.notification_settings.as_ref()
    }

    pub fn hole(&self) -> Option<ThreadListHole> {
        self.hole
    }

    pub fn is_loading(&self) -> bool {
        self.is_loading
    }

    pub fn rows(&self) -> &[ThreadRow] {
        &self.rows
    }

    fn is_top_message_changed(&self, changes: &Changes) -> bool {
        let tops: BTreeSet<_> = self.rows.iter().map(|row| row.index.id).collect();
        changes.messages.operations.get(&self.chat).into_iter().flatten().any(|operation| operation.touches(&tops))
    }

    fn is_affected(&self, changes: &Changes) -> bool {
        let (chat, messages, threads) = (self.chat, &changes.messages, &changes.threads);
        let has_new_threads = [&threads.peers, &threads.pinned, &threads.list_states, &changes.interface_states]
            .into_iter()
            .any(|peers| peers.contains(&chat));
        let is_kind_affected = || match self.kind {
            ThreadListKind::Topics { counter_kinds } => {
                let mut keys = messages.counters.stats.keys();
                keys.any(|key| key.peer == chat && key.thread.is_some() && counter_kinds & key.kind != 0)
            }
            ThreadListKind::SavedChats => {
                messages.summaries.updated.keys().any(|key| key.peer == chat)
                    || messages.pending_actions.summaries.keys().any(|key| key.peer == chat)
                    || self.is_top_message_changed(changes)
            }
        };
        has_new_threads || changes.peers.notifications.settings.contains_key(&chat) || is_kind_affected()
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_affected = self.is_affected(changes);
        if is_affected {
            self.refresh(tables);
        }
        is_affected
    }

    pub fn refresh(&mut self, tables: &Tables) {
        *self = Self::new(tables, self.chat, self.kind);
    }
}

impl MessageOperation {
    pub(crate) fn touches(&self, ids: &BTreeSet<MessageId>) -> bool {
        match self {
            Self::Insert(message) => ids.contains(&message.index.id),
            Self::Remove(messages) => messages.iter().any(|message| ids.contains(&message.index.id)),
            Self::UpdateEmbeddedMedia(index, _) | Self::UpdateTimestamp(index, _) => ids.contains(&index.id),
            _ => false,
        }
    }
}

pub struct ThreadInfoView {
    chat: PeerId,
    thread: i64,
    info: Option<ThreadInfo>,
}

impl ThreadInfoView {
    pub fn new(tables: &Tables, chat: PeerId, thread: i64) -> Self {
        Self { chat, thread, info: tables.threads.info(chat, thread) }
    }

    pub fn info(&self) -> Option<&ThreadInfo> {
        self.info.as_ref()
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        changes.threads.peers.contains(&self.chat)
            && assign(&mut self.info, tables.threads.info(self.chat, self.thread))
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq)]
struct ThreadExtent {
    holes: Option<IdRanges>,
    newest: Option<i32>,
}

pub struct ThreadHolesView {
    place: HolePlace,
    extent: ThreadExtent,
}

impl ThreadHolesView {
    pub fn new(tables: &Tables, chat: PeerId, thread: i64, namespace: i32) -> Self {
        let place = HolePlace::everywhere(chat, namespace, Some(thread));
        Self { extent: tables.thread_extent(&place), place }
    }

    pub fn holes(&self) -> Option<&IdRanges> {
        self.extent.holes.as_ref()
    }

    pub fn newest(&self) -> Option<i32> {
        self.extent.newest
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let place = &self.place;
        let is_touched = changes.messages.operations.contains_key(&place.peer)
            || changes.messages.holes.keys().any(|other| {
                (other.peer, other.thread, other.namespace) == (place.peer, place.thread, place.namespace)
            });
        is_touched && self.refresh(tables)
    }

    pub fn refresh(&mut self, tables: &Tables) -> bool {
        assign(&mut self.extent, tables.thread_extent(&self.place))
    }
}

impl Tables {
    fn thread_extent(&self, place: &HolePlace) -> ThreadExtent {
        let (holes, thread) = (&self.history.holes, place.thread.unwrap_or(0));
        let newest = self.history.lists.thread(place.peer, place.namespace, thread).latest();
        ThreadExtent {
            holes: holes.is_prepared(place).then(|| holes.closest(place, &ALL_IDS)),
            newest: newest.map(|index| index.id.id),
        }
    }
}

pub struct SavedChatCountView {
    chat: PeerId,
    count: Option<i64>,
}

impl SavedChatCountView {
    pub fn new(tables: &Tables, chat: PeerId) -> Self {
        let is_loaded = tables.threads.list_state(chat).is_some_and(|state| state.valid_boundary.is_some());
        Self { chat, count: is_loaded.then(|| tables.threads.count(chat)) }
    }

    pub fn count(&self) -> Option<i64> {
        self.count
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_affected = changes.threads.peers.contains(&self.chat);
        if is_affected {
            *self = Self::new(tables, self.chat);
        }
        is_affected
    }
}

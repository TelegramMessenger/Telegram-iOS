use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::chat_list::{ChatIndex, ChatOperation};
use crate::counters::CounterStats;
use crate::host::{Object, Peer};
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::interface_states::InterfaceState;
use crate::message::StoredMessage;
use crate::message_lists::Start;
use crate::postbox::{Changes, Tables};
use crate::read_states::{PeerReadStates, ReadPosition, ReadState};
use crate::rendered_message::Message;
use crate::stories::StoryStats;
use crate::threads::ThreadInfo;

const GROUP_LIMIT: usize = 10;
const LISTED_THREADS: usize = 5;
const MESSAGES_BEFORE_UPGRADE: usize = 2;

pub type CachedDataExtract = Rc<dyn Fn(&[u8]) -> Option<Object>>;

#[derive(Clone, Default)]
pub struct ChatRowParts {
    pub counter_kinds: i32,
    pub cached_data: Option<CachedDataExtract>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChatThread {
    pub thread: i64,
    pub info: ThreadInfo,
    pub peer: Option<Object>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChatReadState {
    pub states: PeerReadStates,
    pub is_muted: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChatRow {
    pub index: ChatIndex,
    pub top: Option<MessageIndex>,
    pub messages: Vec<Message>,
    pub read_state: Option<ChatReadState>,
    pub notification_settings: Option<Object>,
    pub is_silenced: bool,
    pub interface_state: Option<InterfaceState>,
    pub peers: BTreeMap<PeerId, Object>,
    pub associated: Option<PeerId>,
    pub presence: Option<Object>,
    pub counters: BTreeMap<i32, CounterStats>,
    pub top_thread: Option<ChatThread>,
    pub first_threads: Vec<ChatThread>,
    pub has_failed_messages: bool,
    pub is_contact: bool,
    pub message_timeout: Option<i32>,
    pub stories: Option<StoryStats>,
    pub cached_data: Option<Object>,
}

impl ChatRow {
    pub fn id(&self) -> PeerId {
        self.index.peer()
    }

    pub fn peer(&self) -> Option<&Object> {
        self.peers.get(&self.id())
    }

    fn shown_peers(&self) -> impl Iterator<Item = PeerId> + '_ {
        let messages = self.messages.iter();
        self.peers.keys().copied().chain(messages.flat_map(|message| message.peers.keys().copied())).chain([self.id()])
    }
}

pub(crate) fn updated_chats(tables: &Tables, changes: &Changes) -> BTreeSet<PeerId> {
    let inserted = changes.chats.operations.values().flatten().filter_map(|operation| match operation {
        ChatOperation::Insert(entry) => Some(entry.index().peer()),
        ChatOperation::Remove(_) => None,
    });
    let mut chats: BTreeSet<PeerId> = inserted.collect();
    chats.extend(changes.peers.cached_data.keys());
    chats.extend(changes.messages.counters.stats.keys().filter(|key| key.thread.is_none()).map(|key| key.peer));
    chats.extend(changes.threads.previous_summaries.keys());
    chats.extend(&changes.threads.peers);
    chats.extend(&changes.stories.peer_states);
    chats.extend(tables.history.failed.updated_peers());
    chats
}

fn is_updated_peer(changes: &Changes, peer: PeerId) -> bool {
    let changes = &changes.peers;
    changes.peers.contains_key(&peer)
        || changes.presences.contains_key(&peer)
        || changes.notifications.settings.contains_key(&peer)
}

impl Tables {
    fn chat_thread(&self, thread: i64, info: ThreadInfo, threads_are_peers: bool) -> ChatThread {
        let peer = threads_are_peers.then(|| self.peers.peers.get(PeerId::from_i64(thread))).flatten();
        ChatThread { thread, info, peer }
    }

    fn message_before_upgrade(&self, associated: MessageId) -> Option<StoredMessage> {
        let list = self.history.lists.history(associated.peer, associated.namespace);
        let indices = list.earlier(Start::EDGE, None, MESSAGES_BEFORE_UPGRADE);
        let mut messages = indices.into_iter().filter_map(|index| self.history.get(index));
        messages.find(|message| !self.history.host.is_upgrade_message(message))
    }

    fn chat_messages(&self, mut messages: Vec<StoredMessage>, associated: Option<MessageId>) -> Vec<Message> {
        if let ([message], Some(associated)) = (messages.as_slice(), associated) {
            if self.history.host.is_upgrade_message(message) {
                messages = self.message_before_upgrade(associated).map_or(messages, |message| vec![message]);
            }
        }
        messages.into_iter().map(|message| self.render(message)).collect()
    }

    fn chat_read_state(&self, chat: PeerId, lists_threads: bool) -> Option<ChatReadState> {
        if !lists_threads {
            return Some(ChatReadState { states: self.history.read_states.get(chat)?, is_muted: false });
        }
        let summary = self.threads.summary(chat).unwrap_or_default();
        let states = PeerReadStates::from([(
            0,
            ReadState {
                position: ReadPosition::Ids { incoming: 1, outgoing: 0, known: 0 },
                count: summary.unread,
                is_marked_unread: false,
            },
        )]);
        Some(ChatReadState { states, is_muted: summary.unread > 0 && !summary.has_unmuted_unread })
    }

    pub(crate) fn chat_peers(&self, peer: &Peer, object: &Object) -> BTreeMap<PeerId, Object> {
        let associated = peer.associated.and_then(|peer| Some((peer, self.peers.peers.get(peer)?)));
        associated.into_iter().chain([(peer.id, object.clone())]).collect()
    }

    pub(crate) fn render_chat(&self, index: ChatIndex, top: Option<MessageIndex>, parts: &ChatRowParts) -> ChatRow {
        let id = index.peer();
        let host = self.peers.host();
        let peer = self.peer_object(id);
        let peers = peer.as_ref().map(|(object, peer)| self.chat_peers(peer, object)).unwrap_or_default();
        let associated = peer.as_ref().and_then(|(_, peer)| peer.associated);
        let associated_object = associated.and_then(|peer| peers.get(&peer)).map(Vec::as_slice);
        let threads_are_peers =
            peer.as_ref().is_some_and(|(object, _)| host.threads_are_peers(object, associated_object));
        let settings_peer = peer.as_ref().map_or(id, |(_, peer)| peer.settings_peer());
        let settings = self.peers.notifications.effective(settings_peer);
        let lists_threads = self.lists_threads(id);
        let cached_data = self.peers.cached_data.get(id);
        let cached_data = cached_data.as_deref();
        let cached_history = cached_data.and_then(|data| host.cached_peer_data(data).associated_history);
        let messages = top.and_then(|top| self.history.group(top.id, GROUP_LIMIT)).unwrap_or_default();
        let top_message = messages.first().filter(|_| lists_threads);
        let top_thread = top_message.and_then(|message| {
            Some(self.chat_thread(message.thread?, self.threads.info(id, message.thread?)?, threads_are_peers))
        });
        let threads = if lists_threads { self.threads.items(id, LISTED_THREADS) } else { Vec::new() };
        ChatRow {
            index,
            top,
            messages: self.chat_messages(messages, cached_history),
            read_state: self.chat_read_state(id, lists_threads),
            is_silenced: peers.get(&settings_peer).is_some_and(|peer| self.is_silenced(peer, settings.as_ref())),
            notification_settings: settings,
            interface_state: self.interface_states.get(id, None),
            presence: self.peers.presences.get(peer.as_ref().map_or(id, |(_, peer)| peer.identity())),
            counters: self.history.counters.stats_of_kinds(id, None, parts.counter_kinds),
            top_thread,
            first_threads: threads
                .into_iter()
                .map(|item| self.chat_thread(item.thread, item.info, threads_are_peers))
                .collect(),
            has_failed_messages: self.history.failed.contains(id),
            is_contact: self.peers.is_contact(id),
            message_timeout: cached_data.and_then(|data| host.message_timeout(data)),
            stories: self.stories.stats(id),
            cached_data: parts.cached_data.as_ref().and_then(|extract| extract(cached_data?)),
            associated,
            peers,
        }
    }

    pub(crate) fn refresh_chat(
        &self,
        row: &mut ChatRow,
        parts: &ChatRowParts,
        chats: &BTreeSet<PeerId>,
        changes: &Changes,
    ) -> bool {
        let is_touched = changes.unread.is_reindex_needed
            || chats.contains(&row.id())
            || row.shown_peers().any(|peer| is_updated_peer(changes, peer));
        is_touched && crate::view::assign(row, self.render_chat(row.index, row.top, parts))
    }
}

use std::cmp::Reverse;
use std::collections::BTreeMap;

use crate::chat_filter::{ChatFilter, ThreadUnread};
use crate::chat_list::{ChatEntry, ChatInclusion, ChatIndex, GroupId, ROOT_GROUP};
use crate::host::Object;
use crate::ids::{MessageIndex, PeerId};
use crate::interface_states::InterfaceState;
use crate::postbox::Tables;
use crate::read_states::ReadState;
use crate::tag_summaries::{TagSummary, TagSummaryKey};

pub type FoundPeer = (PeerId, BTreeMap<PeerId, Object>);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct NamespaceChat {
    pub index: ChatIndex,
    pub read_state: Option<ReadState>,
    pub top_attributes: Vec<Object>,
    pub tag_summary: Option<TagSummary>,
    pub interface_state: Option<InterfaceState>,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum NamespaceEntry {
    Hole(MessageIndex),
    Chat(Box<NamespaceChat>),
}

impl NamespaceEntry {
    pub fn index(&self) -> ChatIndex {
        match self {
            Self::Hole(index) => ChatIndex::unpinned(*index),
            Self::Chat(chat) => chat.index,
        }
    }
}

impl Tables {
    pub fn matching_chats(
        &self,
        group: GroupId,
        filter: Option<&ChatFilter>,
        limit: usize,
        matches: impl Fn(PeerId, &Object) -> bool,
    ) -> Vec<PeerId> {
        let is_filtered_in = |id: PeerId| {
            filter.is_none_or(|filter| {
                filter.pinned.contains(&id) || self.filter_includes(filter, id, group, ThreadUnread::Ignored)
            })
        };
        let mut chats = Vec::new();
        self.chat_list.each(group, |entry| {
            if let ChatEntry::Chat { index, .. } = entry {
                let peer = self.peers.peers.get(index.peer());
                if peer.is_some_and(|peer| is_filtered_in(index.peer()) && matches(index.peer(), &peer)) {
                    chats.push(index.peer());
                }
            }
            limit == 0 || chats.len() < limit
        });
        chats
    }

    pub fn is_unread(&self, peer: PeerId) -> bool {
        self.is_chat_unread(peer, ThreadUnread::Ignored)
    }

    pub fn matching_chat_count(&self, filter: &ChatFilter) -> usize {
        let mut others = filter.included.clone();
        let mut count = 0;
        for group in [ROOT_GROUP].into_iter().chain(filter.groups.iter().copied()) {
            count += self.chat_list.count(group, |id| {
                let is_included = self.filter_includes(filter, id, group, ThreadUnread::Ignored);
                if is_included {
                    others.remove(&id);
                }
                is_included
            });
        }
        count + others.into_iter().filter(|id| self.chat_list.listed(*id).is_some()).count()
    }

    pub fn next_unread_chat(
        &self,
        group: GroupId,
        from: Option<ChatIndex>,
        is_upward: bool,
        skips_silenced: bool,
    ) -> Option<ChatIndex> {
        let mut chats = Vec::new();
        self.chat_list.each(group, |entry| {
            chats.extend(matches!(entry, ChatEntry::Chat { .. }).then(|| entry.index()));
            true
        });
        if is_upward {
            chats.reverse();
        }
        let is_passed =
            |index: &ChatIndex| from.is_some_and(|from| if is_upward { *index <= from } else { *index >= from });
        let is_counted = |id| {
            let Some((object, peer)) = self.peer_object(id) else { return false };
            !self.is_silenced(&object, self.peers.notifications.effective(peer.settings_peer()).as_ref())
        };
        chats.into_iter().find(|index| {
            !is_passed(index) && self.is_unread(index.peer()) && (!skips_silenced || is_counted(index.peer()))
        })
    }

    fn namespace_chat(&self, index: ChatIndex, namespace: i32, tag: Option<u32>) -> Option<NamespaceChat> {
        let peer = index.peer();
        let top = self.history.index.top(peer, namespace);
        let index = match index {
            _ if index.message.id.namespace == namespace => index,
            ChatIndex { pin: None, .. } => ChatIndex::unpinned(top?),
            ChatIndex { pin: Some(_), .. } => return None,
        };
        let key = |tag| TagSummaryKey { peer, namespace, tag, thread: None, custom_tag: None };
        Some(NamespaceChat {
            index,
            read_state: self.history.read_states.get(peer).and_then(|states| states.get(&namespace).cloned()),
            top_attributes: top.and_then(|top| self.history.get(top)).map_or_else(Vec::new, |top| top.attributes),
            tag_summary: tag.and_then(|tag| self.history.summaries.get(&key(tag))),
            interface_state: self.interface_states.get(peer, None),
        })
    }

    pub fn namespace_chats(&self, group: GroupId, namespace: i32, tag: Option<u32>) -> Vec<NamespaceEntry> {
        let mut chats = Vec::new();
        self.chat_list.each(group, |entry| {
            chats.extend(match entry {
                ChatEntry::Hole(index) => (index.id.namespace == namespace).then_some(NamespaceEntry::Hole(index)),
                ChatEntry::Chat { index, .. } => {
                    self.namespace_chat(index, namespace, tag).map(|chat| NamespaceEntry::Chat(Box::new(chat)))
                }
            });
            true
        });
        chats.sort_by_key(|chat| Reverse(chat.index()));
        chats
    }

    pub fn search_peers(&self, query: &str, filter: Option<&ChatFilter>) -> Vec<FoundPeer> {
        let is_listed = |peer: &PeerId| self.chat_list.listed(*peer).is_some();
        let found = self.peers.names.matching(&**self.peers.host(), query);
        let (mut chats, mut contacts): (Vec<_>, Vec<_>) = found.into_iter().partition(is_listed);
        chats.sort_by_key(|peer| Reverse(self.chat_list.listed(*peer).map(|(_, index)| index)));
        let associated = chats.iter().flat_map(|peer| self.peers.associated(*peer)).filter(is_listed);
        let associated: Vec<_> = associated.filter(|peer| !chats.contains(peer)).collect();
        chats.extend(associated);
        contacts.retain(|peer| self.peers.is_contact(*peer) && !chats.contains(peer));
        let is_filtered_in = |peer: &PeerId| {
            let group = match self.chat_list.place(*peer).inclusion {
                ChatInclusion::Included { group, .. } => group,
                ChatInclusion::Excluded => ROOT_GROUP,
            };
            filter.is_none_or(|filter| self.filter_includes(filter, *peer, group, ThreadUnread::Ignored))
        };
        chats.retain(is_filtered_in);
        contacts.retain(is_filtered_in);
        let chats = chats.into_iter().filter_map(|id| {
            let (object, peer) = self.peer_object(id)?;
            Some((id, self.chat_peers(&peer, &object)))
        });
        let mut named: Vec<_> = contacts
            .into_iter()
            .filter_map(|id| {
                let (object, peer) = self.peer_object(id)?;
                Some((peer.name.last_name_first(), (id, BTreeMap::from([(id, object)]))))
            })
            .collect();
        named.sort();
        chats.chain(named.into_iter().map(|(_, found)| found)).collect()
    }
}

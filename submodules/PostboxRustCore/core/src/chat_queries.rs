use std::cmp::Reverse;

use crate::chat_list::{ChatEntry, ChatIndex, GroupId};
use crate::host::Object;
use crate::ids::MessageIndex;
use crate::interface_states::InterfaceState;
use crate::postbox::Tables;
use crate::read_states::ReadState;
use crate::tag_summaries::{TagSummary, TagSummaryKey};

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
}

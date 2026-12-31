use std::cmp::Reverse;
use std::collections::BTreeMap;

use crate::chat_filter::ThreadUnread;
use crate::chat_list::{ChatEntry, GroupId, ROOT_GROUP};
use crate::host::Object;
use crate::ids::PeerId;
use crate::postbox::{Changes, Tables};
use crate::rendered_message::Message;
use crate::unread_counters::UnreadCounts;

const LISTED_CHATS: usize = 8;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChatGroupPeer {
    pub id: PeerId,
    pub peers: BTreeMap<PeerId, Object>,
    pub is_unread: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ChatGroupRow {
    pub group: GroupId,
    pub message: Option<Message>,
    pub chats: Vec<ChatGroupPeer>,
    pub unread: UnreadCounts,
}

impl Tables {
    fn chat_group_row(&self, group: GroupId) -> Option<ChatGroupRow> {
        let mut chats = Vec::new();
        let mut unpinned = 0;
        self.chat_list.each(group, |entry| {
            if let ChatEntry::Chat { index, top: Some(top) } = entry {
                if !self.chat_list.is_hidden(index.peer()) {
                    chats.push(top);
                    unpinned += usize::from(index.pin.is_none());
                }
            }
            unpinned < LISTED_CHATS
        });
        chats.sort_by_key(|top| Reverse(*top));
        chats.truncate(LISTED_CHATS);
        let peer = |id| {
            let (object, peer) = self.peer_object(id)?;
            let is_unread = self.is_chat_unread(id, ThreadUnread::Unmuted);
            Some(ChatGroupPeer { id, peers: self.chat_peers(&peer, &object), is_unread })
        };
        let message = match chats.as_slice() {
            [] => return None,
            [top] if self.peers.peers.get(top.id.peer).is_some() => self.history.get(*top),
            _ => None,
        };
        Some(ChatGroupRow {
            group,
            message: message.map(|message| self.render(message)),
            chats: chats.iter().filter_map(|top| peer(top.id.peer)).collect(),
            unread: self.unread.summary(group),
        })
    }

    pub(crate) fn chat_group_rows(&self) -> Vec<ChatGroupRow> {
        self.chat_list.groups().into_iter().filter_map(|group| self.chat_group_row(group)).collect()
    }
}

pub(crate) fn replay_groups(rows: &mut Vec<ChatGroupRow>, tables: &Tables, changes: &Changes) -> bool {
    if !changes.chats.hidden.is_empty() || changes.chats.operations.keys().any(|group| *group != ROOT_GROUP) {
        *rows = tables.chat_group_rows();
        return true;
    }
    let mut is_updated = false;
    for row in rows {
        for chat in row.chats.iter_mut().filter(|chat| tables.history.read_states.is_altered(chat.id)) {
            chat.is_unread = tables.is_chat_unread(chat.id, ThreadUnread::Unmuted);
        }
        if let Some(unread) = changes.unread.summaries.get(&row.group) {
            row.unread.clone_from(unread);
            is_updated = true;
        }
    }
    is_updated
}

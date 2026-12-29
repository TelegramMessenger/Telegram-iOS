use std::collections::{BTreeMap, BTreeSet};

use crate::chat_list::{ChatInclusion, ChatIndex, GroupId};
use crate::ids::{MessageIndex, PeerId};
use crate::postbox::{Changes, Tables};
use crate::rendered_message::Message;
use crate::view::assign;

pub struct LatestChatHoleView {
    group: GroupId,
    hole: Option<MessageIndex>,
}

fn latest_hole(tables: &Tables, group: GroupId) -> Option<MessageIndex> {
    tables.chat_list.holes(group).into_iter().max()
}

impl LatestChatHoleView {
    pub fn new(tables: &Tables, group: GroupId) -> Self {
        Self { group, hole: latest_hole(tables, group) }
    }

    pub fn hole(&self) -> Option<MessageIndex> {
        self.hole
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        changes.chats.operations.contains_key(&self.group) && assign(&mut self.hole, latest_hole(tables, self.group))
    }
}

pub struct LatestMessagesView {
    messages: BTreeMap<PeerId, Option<Message>>,
}

fn latest_message(tables: &Tables, peer: PeerId) -> Option<Message> {
    tables.message(tables.chat_list.place(peer).top?.id)
}

impl LatestMessagesView {
    pub fn new(tables: &Tables, peers: BTreeSet<PeerId>) -> Self {
        Self { messages: peers.into_iter().map(|peer| (peer, latest_message(tables, peer))).collect() }
    }

    pub fn messages(&self) -> impl Iterator<Item = (PeerId, &Message)> {
        self.messages.iter().filter_map(|(peer, message)| Some((*peer, message.as_ref()?)))
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut is_updated = false;
        for (peer, message) in &mut self.messages {
            if changes.messages.operations.contains_key(peer) {
                *message = latest_message(tables, *peer);
                is_updated = true;
            }
        }
        is_updated
    }
}

pub struct ChatPlaceView {
    peer: PeerId,
    index: Option<ChatIndex>,
    inclusion: ChatInclusion,
}

impl ChatPlaceView {
    pub fn new(tables: &Tables, peer: PeerId) -> Self {
        let place = tables.chat_list.place(peer);
        Self { peer, index: place.listed(peer).map(|(_, index)| index), inclusion: place.inclusion }
    }

    pub fn index(&self) -> Option<ChatIndex> {
        self.index
    }

    pub fn inclusion(&self) -> ChatInclusion {
        self.inclusion
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        if !changes.chats.inclusions.contains_key(&self.peer) && !changes.messages.operations.contains_key(&self.peer) {
            return false;
        }
        let Self { index, inclusion, .. } = Self::new(tables, self.peer);
        let is_moved = assign(&mut self.index, index);
        assign(&mut self.inclusion, inclusion) || is_moved
    }
}

pub struct ListedChatView {
    peer: PeerId,
    is_listed: bool,
}

impl ListedChatView {
    pub fn new(tables: &Tables, peer: PeerId) -> Self {
        Self { peer, is_listed: tables.chat_list.listed(peer).is_some() }
    }

    pub fn is_listed(&self) -> bool {
        self.is_listed
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        changes.chats.inclusions.contains_key(&self.peer)
            && assign(&mut self.is_listed, tables.chat_list.listed(self.peer).is_some())
    }
}

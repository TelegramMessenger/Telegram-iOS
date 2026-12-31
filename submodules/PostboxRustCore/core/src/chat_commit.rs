use std::collections::{BTreeMap, BTreeSet};

use crate::chat_list::{ChatBound, ChatEntry, ChatPlace, GroupId, ROOT_GROUP};
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::peer_names::NameCategories;
use crate::postbox::{Changes, Tables};

const USER_NAMESPACE: i32 = 0;
const SECRET_CHAT_NAMESPACE: i32 = 2;

pub(crate) type MovedChats = BTreeMap<PeerId, [Option<GroupId>; 2]>;

impl Tables {
    pub(crate) fn commit_chat_list(&self, changes: &mut Changes) -> MovedChats {
        let mut peers: BTreeSet<PeerId> = changes.messages.operations.keys().copied().collect();
        peers.extend(&changes.interface_states);
        peers.extend(changes.chats.inclusions.keys());
        let secret_chats = peers.iter().filter(|peer| peer.namespace == SECRET_CHAT_NAMESPACE);
        let users: Vec<_> = secret_chats
            .filter_map(|peer| self.peers.peer(*peer)?.associated)
            .filter(|peer| peer.namespace == USER_NAMESPACE)
            .collect();
        peers.extend(users);
        self.chat_list.prepare(ROOT_GROUP);
        let mut moved = MovedChats::new();
        for peer in peers {
            let (previous, place) = self.move_chat(peer, changes);
            let [previous, current] = [previous, place].map(|place| place.listed(peer).map(|(group, _)| group));
            if previous.is_some() != current.is_some() {
                self.peers.names.set_category(peer, NameCategories::CHATS, current.is_some());
            }
            if previous != current {
                moved.insert(peer, [previous, current]);
            }
        }
        moved
    }

    fn move_chat(&self, peer: PeerId, changes: &mut Changes) -> (ChatPlace, ChatPlace) {
        let previous = self.chat_list.place(peer);
        let previous_index = previous.listed(peer);
        if let Some((group, _)) = previous_index {
            self.chat_list.prepare(group);
        }
        let message = self.history.top(peer);
        let timestamp = self.interface_states.get(peer, None).and_then(|state| state.override_timestamp);
        let top = match (message, timestamp) {
            (Some(message), timestamp) => Some(MessageIndex {
                timestamp: timestamp.map_or(message.timestamp, |time| message.timestamp.max(time)),
                ..message
            }),
            (None, Some(0) | None) => None,
            (None, Some(timestamp)) => Some(MessageIndex { id: MessageId { peer, namespace: 0, id: 1 }, timestamp }),
        };
        let inclusion = changes.chats.inclusions.get(&peer).copied().unwrap_or(previous.inclusion);
        let place = ChatPlace { top, inclusion };
        self.chat_list.set_place(peer, &place);
        if let Some((group, index)) = previous_index {
            self.chat_list.remove(group, ChatBound::chat(index), &mut changes.chats);
        }
        if let Some((group, index)) = place.listed(peer) {
            self.chat_list.insert(group, ChatEntry::Chat { index, top: message }, &mut changes.chats);
        }
        (previous, place)
    }
}

use std::collections::BTreeSet;
use std::rc::Rc;

use crate::chat_list::{GroupId, ROOT_GROUP};
use crate::counters::CounterKey;
use crate::host::Object;
use crate::ids::PeerId;
use crate::postbox::Tables;
use crate::read_states::is_unread;

pub struct ChatFacts {
    pub peer: Object,
    pub is_silenced: bool,
    pub is_unread: bool,
    pub is_contact: bool,
    pub has_counted_messages: Option<bool>,
}

#[derive(Clone)]
pub struct ChatFilter {
    pub included: BTreeSet<PeerId>,
    pub excluded: BTreeSet<PeerId>,
    pub pinned: Vec<PeerId>,
    pub groups: Vec<GroupId>,
    pub counter_kind: Option<i32>,
    pub includes: Rc<dyn Fn(&ChatFacts) -> bool>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ThreadUnread {
    Unmuted,
    Ignored,
}

impl Tables {
    pub(crate) fn lists_threads(&self, peer: PeerId) -> bool {
        self.counts_threads(peer) && !self.shows_as_regular_chat(peer)
    }

    pub(crate) fn is_chat_unread(&self, peer: PeerId, threads: ThreadUnread) -> bool {
        if threads == ThreadUnread::Unmuted && self.lists_threads(peer) {
            return self.threads.summary(peer).is_some_and(|summary| summary.has_unmuted_unread);
        }
        self.history.read_states.get(peer).is_some_and(|states| is_unread(&states))
    }

    pub fn filter_includes(&self, filter: &ChatFilter, id: PeerId, group: GroupId, threads: ThreadUnread) -> bool {
        let Some((object, peer)) = self.peer_object(id) else { return false };
        if filter.pinned.contains(&id) || filter.excluded.contains(&peer.identity()) {
            return false;
        }
        if filter.included.contains(&peer.identity()) {
            return true;
        }
        if group != ROOT_GROUP && !filter.groups.contains(&group) {
            return false;
        }
        let settings = self.peers.notifications.effective(peer.settings_peer());
        let has_counted_messages =
            |kind| self.history.counters.stats(&CounterKey::of_chat(id, kind)).is_some_and(|stats| stats.count > 0);
        (filter.includes)(&ChatFacts {
            is_silenced: self.is_silenced(&object, settings.as_ref()),
            is_unread: self.is_chat_unread(id, threads),
            is_contact: self.peers.is_contact(peer.settings_peer()),
            has_counted_messages: filter.counter_kind.map(has_counted_messages),
            peer: object,
        })
    }
}

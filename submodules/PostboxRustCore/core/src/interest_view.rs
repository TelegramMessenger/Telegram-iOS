use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::history_entries::{count_to_anchor, Anchor, HistoryEntry, ViewHole};
use crate::history_view::{HistoryAnchor, HistoryRequest, HistoryView};
use crate::host::Object;
use crate::ids::{MessageIndex, PeerId};
use crate::postbox::{Changes, Tables};
use crate::rendered_message::Message;
use crate::view::{assign, View};

const MEDIA_LIMIT: usize = 3;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct InterestKey {
    pub peer: PeerId,
    pub thread: Option<i64>,
    pub namespace: i32,
    pub count: usize,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InterestMedia {
    pub media: Object,
    pub peer: Object,
    pub is_author_contact: bool,
    pub index: MessageIndex,
}

pub struct InterestView {
    key: InterestKey,
    anchor: HistoryAnchor,
    history: HistoryView,
    hole: Option<ViewHole>,
    media: Vec<InterestMedia>,
    rendered: BTreeMap<u32, Rc<Message>>,
}

fn might_carry_media(entry: &HistoryEntry) -> bool {
    let stored = entry.stored();
    !stored.embedded_media.is_empty() || !stored.referenced_media.is_empty()
}

fn unread_anchor(tables: &Tables, key: InterestKey) -> HistoryAnchor {
    let states = tables.history.read_states.get(key.peer).unwrap_or_default();
    let state = states.get(&key.namespace).filter(|state| state.count != 0);
    state.map_or(HistoryAnchor::Latest, |state| state.anchor(key.peer, key.namespace))
}

fn history(tables: &Tables, key: InterestKey, anchor: HistoryAnchor) -> HistoryView {
    let location = tables.chat_location(key.peer, key.thread);
    HistoryView::unrendered(tables, HistoryRequest::new(location, anchor, key.count))
}

impl InterestView {
    pub fn new(tables: &Tables, key: InterestKey) -> Self {
        let anchor = unread_anchor(tables, key);
        let history = history(tables, key, anchor);
        let mut view = Self { key, anchor, history, hole: None, media: Vec::new(), rendered: BTreeMap::new() };
        view.update(tables);
        view
    }

    pub fn hole(&self) -> Option<ViewHole> {
        self.hole
    }

    pub fn media(&self) -> &[InterestMedia] {
        &self.media
    }

    fn update_rendered(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let (media, peers) = (&changes.messages.media, &changes.peers.peers);
        if media.is_empty() && peers.is_empty() {
            return false;
        }
        let mut is_updated = false;
        for message in self.rendered.values_mut() {
            let mut updated = Message::clone(message);
            let media_change = tables.update_message_media(&mut updated, media);
            let has_other_peers =
                media_change == Some(true) || message.peers.keys().any(|peer| peers.contains_key(peer));
            if has_other_peers {
                tables.reload_message_peers(&mut updated);
            }
            if media_change.is_some() || has_other_peers {
                *message = Rc::new(updated);
                is_updated = true;
            }
        }
        is_updated
    }

    fn render(&mut self, tables: &Tables, entry: &HistoryEntry) -> Rc<Message> {
        let stored = entry.stored();
        let known = self.rendered.get(&stored.stable_id);
        if let Some(message) = known.filter(|message| message.stored.stable_version == stored.stable_version) {
            return message.clone();
        }
        let message = Rc::new(tables.render(stored.clone()));
        self.rendered.insert(stored.stable_id, message.clone());
        message
    }

    fn update(&mut self, tables: &Tables) -> bool {
        let hole = self.history.hole();
        let mut media = Vec::new();
        if let Some(sample) = self.history.sample() {
            let entries = sample.unrendered.clone();
            if matches!(sample.anchor, Anchor::Index(_)) {
                let position = count_to_anchor(&entries, sample.anchor, HistoryEntry::index).saturating_sub(1);
                for entry in entries[position..].iter().filter(|entry| might_carry_media(entry)) {
                    let message = self.render(tables, entry);
                    let is_author_contact = tables.is_contact_author(&message);
                    let index = message.stored.index;
                    if let Some(peer) = message.peers.get(&index.id.peer) {
                        let items = message.media.iter().cloned();
                        media.extend(items.map(|media| InterestMedia {
                            media,
                            peer: peer.clone(),
                            is_author_contact,
                            index,
                        }));
                    }
                    if media.len() >= MEDIA_LIMIT {
                        break;
                    }
                }
            }
            let shown: BTreeSet<_> = entries.iter().map(|entry| entry.stored().stable_id).collect();
            self.rendered.retain(|id, _| shown.contains(id));
        }
        assign(&mut self.hole, hole) | assign(&mut self.media, media)
    }
}

impl View for InterestView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_rendered_updated = self.update_rendered(tables, changes);
        let has_new_states = self.key.thread.is_none() && tables.history.read_states.is_altered(self.key.peer);
        if has_new_states {
            let anchor = unread_anchor(tables, self.key);
            if anchor != self.anchor {
                self.anchor = anchor;
                self.history = history(tables, self.key, anchor);
                return self.update(tables);
            }
        }
        if !self.history.replay(tables, changes) {
            return is_rendered_updated && self.update(tables);
        }
        let location = self.history.location();
        let (peers, thread) = (location.peers(), location.thread());
        if changes.messages.holes.keys().any(|place| peers.contains(&place.peer) && place.thread == thread) {
            let anchor = match self.history.sample().map(|sample| sample.anchor) {
                None => self.anchor,
                Some(Anchor::Earliest) => HistoryAnchor::Earliest,
                Some(Anchor::Latest) => HistoryAnchor::Latest,
                Some(Anchor::Index(index)) => HistoryAnchor::Index(index),
            };
            self.history = history(tables, self.key, anchor);
        }
        self.update(tables)
    }
}

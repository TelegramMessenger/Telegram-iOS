use std::collections::{BTreeMap, BTreeSet};

use crate::chat_list::{ChatInclusion, GroupId};
use crate::host::Object;
use crate::ids::{MessageId, PeerId};
use crate::postbox::{Changes, Tables};
use crate::rendered_message::Message;
use crate::stories::StoryStats;
use crate::view::{assign, View};

type PeerMap<T> = BTreeMap<PeerId, T>;

fn copy_updated(target: &mut PeerMap<Object>, ids: &BTreeSet<PeerId>, updated: &PeerMap<Object>) -> bool {
    let mut is_updated = false;
    for id in ids {
        if let Some(object) = updated.get(id) {
            target.insert(*id, object.clone());
            is_updated = true;
        }
    }
    is_updated
}

fn load(ids: &BTreeSet<PeerId>, get: impl Fn(PeerId) -> Option<Object>) -> PeerMap<Object> {
    ids.iter().filter_map(|id| Some((*id, get(*id)?))).collect()
}

pub struct AssociatedPeersView {
    peers: BTreeSet<PeerId>,
    associated: PeerMap<BTreeSet<PeerId>>,
}

impl AssociatedPeersView {
    pub fn new(tables: &Tables, peers: BTreeSet<PeerId>) -> Self {
        let associated = peers.iter().map(|peer| (*peer, tables.peers.associated(*peer)));
        Self { associated: associated.filter(|(_, sources)| !sources.is_empty()).collect(), peers }
    }

    pub fn associated(&self) -> &PeerMap<BTreeSet<PeerId>> {
        &self.associated
    }
}

impl View for AssociatedPeersView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut updated = false;
        for (id, peer) in &changes.peers.peers {
            let associated = tables.peers.host().peer(peer).associated;
            for (target, sources) in &mut self.associated {
                updated |= Some(*target) != associated && sources.remove(id);
            }
            if let Some(target) = associated.filter(|target| self.peers.contains(target)) {
                updated |= self.associated.entry(target).or_default().insert(*id);
            }
        }
        self.associated.retain(|_, sources| !sources.is_empty());
        updated
    }
}

pub struct CachedPeerDataView {
    peer: PeerId,
    follows_messages: bool,
    data: Option<Object>,
    messages: BTreeMap<MessageId, Message>,
}

impl CachedPeerDataView {
    pub fn new(tables: &Tables, peer: PeerId, follows_messages: bool) -> Self {
        let data = tables.peers.cached_data.get(peer);
        Self { peer, follows_messages, messages: tables.cached_messages(data.as_ref()), data }
    }

    pub fn messages(&self) -> &BTreeMap<MessageId, Message> {
        &self.messages
    }

    pub fn data(&self) -> Option<&Object> {
        self.data.as_ref()
    }
}

impl View for CachedPeerDataView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let updated = changes.peers.cached_data.get(&self.peer).map(|(_, data)| data);
        let is_updated = updated.is_some();
        self.data = updated.or(self.data.as_ref()).cloned();
        if !self.follows_messages {
            return is_updated;
        }
        let messages = message_ids(tables, self.data.as_ref());
        let peers: BTreeSet<_> = messages.iter().map(|id| id.peer).collect();
        let has_changed_message = peers.into_iter().any(|peer| has_changed_message(changes, peer, &messages));
        if is_updated || has_changed_message {
            self.messages = tables.cached_messages(self.data.as_ref());
        }
        is_updated || has_changed_message
    }
}

pub struct BasicPeerView {
    id: PeerId,
    pub peer: Option<Object>,
    pub notification_settings: Option<Object>,
    pub is_contact: bool,
    pub group: Option<GroupId>,
}

impl BasicPeerView {
    pub fn new(tables: &Tables, id: PeerId) -> Self {
        Self {
            id,
            peer: tables.peers.peers.get(id),
            notification_settings: tables.peers.notifications.effective(id),
            is_contact: tables.peers.is_contact(id),
            group: tables.chat_group(id),
        }
    }
}

impl View for BasicPeerView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut updated = false;
        if let Some(peer) = changes.peers.peers.get(&self.id) {
            self.peer = Some(peer.clone());
            updated = true;
        }
        if changes.peers.notifications.settings.contains_key(&self.id) {
            self.notification_settings = tables.peers.notifications.effective(self.id);
            updated = true;
        }
        if changes.peers.contacts.is_some() {
            updated |= assign(&mut self.is_contact, tables.peers.is_contact(self.id));
        }
        if changes.chats.inclusions.contains_key(&self.id) {
            updated |= assign(&mut self.group, tables.chat_group(self.id));
        }
        updated
    }
}

pub struct PeerView {
    id: PeerId,
    contact: PeerId,
    pub peers: PeerMap<Object>,
    pub presences: PeerMap<Object>,
    pub notification_settings: Option<Object>,
    pub cached_data: Option<Object>,
    pub associated_cached_data: PeerMap<Object>,
    pub is_contact: bool,
    pub story_stats: Option<StoryStats>,
    pub member_story_stats: PeerMap<StoryStats>,
    pub messages: BTreeMap<MessageId, Message>,
    pub group: Option<GroupId>,
}

impl PeerView {
    pub fn new(tables: &Tables, id: PeerId) -> Self {
        let peers = &tables.peers;
        let peer = peers.peer(id);
        let contact = peer.as_ref().map_or(id, |peer| peer.identity());
        let cached_data = peers.cached_data.get(contact);
        let members = members(tables, cached_data.as_ref());
        let related = related(tables, id, cached_data.as_ref());
        let associated = peer.and_then(|peer| peer.associated);
        let associated_cached_data = associated.and_then(|id| Some((id, peers.cached_data.get(id)?)));
        Self {
            id,
            contact,
            peers: load(&related, |id| peers.peers.get(id)),
            presences: load(&related, |id| peers.presences.get(id)),
            notification_settings: peers.notifications.effective(contact),
            messages: tables.cached_messages(cached_data.as_ref()),
            group: tables.chat_group(id),
            cached_data,
            associated_cached_data: associated_cached_data.into_iter().collect(),
            is_contact: peers.is_contact(contact),
            story_stats: tables.stories.stats(id),
            member_story_stats: members.iter().filter_map(|id| Some((*id, tables.stories.stats(*id)?))).collect(),
        }
    }

    fn replay_peers(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let peers = &tables.peers;
        let updated = changes.peers.cached_data.get(&self.contact).map(|(_, data)| data);
        if let Some(data) = updated.filter(|data| self.cached_data.as_ref() != Some(data)) {
            self.cached_data = Some(data.clone());
            let related = related(tables, self.id, Some(data));
            self.peers.append(&mut load(&related, |id| peers.peers.get(id)));
            self.presences.append(&mut load(&related, |id| peers.presences.get(id)));
            self.peers.retain(|id, _| related.contains(id));
            self.presences.retain(|id, _| related.contains(id));
            return true;
        }
        let related = related(tables, self.id, self.cached_data.as_ref());
        copy_updated(&mut self.peers, &related, &changes.peers.peers)
            | copy_updated(&mut self.presences, &related, &changes.peers.presences)
    }

    fn replay_messages(&mut self, tables: &Tables, changes: &Changes, previous: &BTreeSet<MessageId>) -> bool {
        let messages = message_ids(tables, self.cached_data.as_ref());
        let is_updated = messages != *previous || has_changed_message(changes, self.id, &messages);
        if is_updated {
            self.messages = tables.cached_messages(self.cached_data.as_ref());
        }
        is_updated
    }

    fn replay_associated(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let Some(peer) = self.peers.get(&self.id).map(|peer| tables.peers.host().peer(peer)) else {
            let updated = assign(&mut self.notification_settings, None);
            return assign(&mut self.associated_cached_data, BTreeMap::new()) | updated;
        };
        let mut updated = false;
        if let Some((_, settings)) = changes.peers.notifications.settings.get(&peer.identity()) {
            self.notification_settings = Some(settings.clone());
            updated = true;
        }
        match peer.associated {
            Some(associated) => {
                if let Some((_, data)) = changes.peers.cached_data.get(&associated) {
                    updated |= self.associated_cached_data.insert(associated, data.clone()).as_ref() != Some(data);
                }
            }
            None => updated |= assign(&mut self.associated_cached_data, BTreeMap::new()),
        }
        updated
    }

    fn replay_stories(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let changed: BTreeSet<PeerId> = changes.stories.peer_states.iter().copied().collect();
        if changed.contains(&self.id) {
            self.story_stats = tables.stories.stats(self.id);
        }
        let members = members(tables, self.cached_data.as_ref());
        let mut updated = false;
        for id in changed.intersection(&members) {
            updated |= match tables.stories.stats(*id) {
                Some(stats) => self.member_story_stats.insert(*id, stats) != Some(stats),
                None => self.member_story_stats.remove(id).is_some(),
            };
        }
        updated
    }
}

fn message_ids(tables: &Tables, cached_data: Option<&Object>) -> BTreeSet<MessageId> {
    cached_data.map(|data| tables.peers.host().cached_peer_data(data).messages).unwrap_or_default()
}

fn has_changed_message(changes: &Changes, peer: PeerId, messages: &BTreeSet<MessageId>) -> bool {
    let operations = changes.messages.operations.get(&peer).into_iter().flatten();
    !messages.is_empty() && operations.into_iter().any(|operation| operation.changes_any(messages))
}

impl Tables {
    fn cached_messages(&self, cached_data: Option<&Object>) -> BTreeMap<MessageId, Message> {
        let ids = message_ids(self, cached_data).into_iter();
        ids.filter_map(|id| Some((id, self.message(id)?))).collect()
    }

    fn chat_group(&self, peer: PeerId) -> Option<GroupId> {
        match self.chat_list.place(peer).inclusion {
            ChatInclusion::Included { group, .. } => Some(group),
            ChatInclusion::Excluded => None,
        }
    }
}

fn members(tables: &Tables, cached_data: Option<&Object>) -> BTreeSet<PeerId> {
    cached_data.map(|data| tables.peers.host().cached_peer_data(data).peers).unwrap_or_default()
}

fn related(tables: &Tables, id: PeerId, cached_data: Option<&Object>) -> BTreeSet<PeerId> {
    let mut related = members(tables, cached_data);
    related.insert(id);
    if let Some(peer) = tables.peers.peer(id) {
        related.extend(peer.related());
    }
    related
}

impl View for PeerView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let messages = message_ids(tables, self.cached_data.as_ref());
        let mut updated = self.replay_peers(tables, changes);
        updated |= self.replay_messages(tables, changes, &messages);
        updated |= self.replay_associated(tables, changes);
        if let Some(contacts) = &changes.peers.contacts {
            updated |= assign(&mut self.is_contact, contacts.contains(&self.contact));
        }
        if changes.chats.inclusions.contains_key(&self.id) {
            updated |= assign(&mut self.group, tables.chat_group(self.id));
        }
        self.replay_stories(tables, changes) | updated
    }
}

pub struct MultiplePeersView {
    ids: BTreeSet<PeerId>,
    pub peers: PeerMap<Object>,
    pub presences: PeerMap<Object>,
}

impl MultiplePeersView {
    pub fn new(tables: &Tables, ids: BTreeSet<PeerId>) -> Self {
        let peers = load(&ids, |id| tables.peers.peers.get(id));
        let presences = load(&ids, |id| tables.peers.presences.get(id));
        Self { ids, peers, presences }
    }
}

impl View for MultiplePeersView {
    fn replay(&mut self, _: &Tables, changes: &Changes) -> bool {
        copy_updated(&mut self.peers, &self.ids, &changes.peers.peers)
            | copy_updated(&mut self.presences, &self.ids, &changes.peers.presences)
    }
}

pub struct ContactIdsView {
    pub remote_count: i32,
    pub peers: BTreeSet<PeerId>,
}

impl ContactIdsView {
    pub fn new(tables: &Tables) -> Self {
        Self { remote_count: tables.metadata.remote_contact_count(), peers: tables.peers.contacts() }
    }
}

impl View for ContactIdsView {
    fn replay(&mut self, _: &Tables, changes: &Changes) -> bool {
        let Some(contacts) = &changes.peers.contacts else { return false };
        let count = changes.peers.remote_contact_count.unwrap_or(self.remote_count);
        assign(&mut self.remote_count, count) | assign(&mut self.peers, contacts.clone())
    }
}

pub struct ContactsView {
    ids: BTreeSet<PeerId>,
    includes_presences: bool,
    account: Option<(PeerId, Object)>,
    peers: PeerMap<Object>,
    pub presences: PeerMap<Object>,
}

impl ContactsView {
    pub fn new(tables: &Tables, account: Option<PeerId>, includes_presences: bool) -> Self {
        let contacts = tables.peers.contacts();
        let peers = load(&contacts, |id| tables.peers.peers.get(id));
        let presences = |id| tables.peers.presences.get(id).filter(|_| includes_presences);
        Self {
            ids: peers.keys().copied().collect(),
            includes_presences,
            account: account.and_then(|id| Some((id, tables.peers.peers.get(id)?))),
            peers,
            presences: load(&contacts, presences),
        }
    }

    pub fn account(&self) -> Option<&Object> {
        self.account.as_ref().map(|(_, peer)| peer)
    }

    pub fn peers(&self) -> impl Iterator<Item = (&PeerId, &Object)> {
        let account = self.account.as_ref().map(|(id, _)| *id);
        self.peers.iter().filter(move |(id, _)| Some(**id) != account)
    }
}

impl View for ContactsView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut updated = false;
        if let Some(contacts) = &changes.peers.contacts {
            let added: BTreeSet<PeerId> = contacts.difference(&self.ids).copied().collect();
            self.peers.retain(|id, _| !self.ids.contains(id) || contacts.contains(id));
            self.presences.retain(|id, _| !self.ids.contains(id) || contacts.contains(id));
            self.peers.append(&mut load(&added, |id| tables.peers.peers.get(id)));
            if self.includes_presences {
                self.presences.append(&mut load(&added, |id| tables.peers.presences.get(id)));
            }
            updated = assign(&mut self.ids, contacts.clone());
        }
        if self.includes_presences {
            updated |= copy_updated(&mut self.presences, &self.ids, &changes.peers.presences);
        }
        updated
    }
}

pub struct IsContactView {
    peer: PeerId,
    is_contact: bool,
}

impl IsContactView {
    pub fn new(tables: &Tables, peer: PeerId) -> Self {
        Self { peer, is_contact: tables.peers.is_contact(peer) }
    }

    pub fn is_contact(&self) -> bool {
        self.is_contact
    }
}

impl View for IsContactView {
    fn replay(&mut self, _: &Tables, changes: &Changes) -> bool {
        let contacts = changes.peers.contacts.as_ref();
        contacts.is_some_and(|contacts| assign(&mut self.is_contact, contacts.contains(&self.peer)))
    }
}

pub struct PresencesView {
    ids: BTreeSet<PeerId>,
    presences: PeerMap<Object>,
}

impl PresencesView {
    pub fn new(tables: &Tables, ids: BTreeSet<PeerId>) -> Self {
        let presences = load(&ids, |id| tables.peers.presences.get(id));
        Self { ids, presences }
    }

    pub fn presences(&self) -> &PeerMap<Object> {
        &self.presences
    }
}

impl View for PresencesView {
    fn replay(&mut self, _: &Tables, changes: &Changes) -> bool {
        copy_updated(&mut self.presences, &self.ids, &changes.peers.presences)
    }
}

pub struct NotificationSettingsView {
    ids: BTreeSet<PeerId>,
    settings: PeerMap<Object>,
}

fn identity(tables: &Tables, id: PeerId) -> PeerId {
    tables.peers.peer(id).map_or(id, |peer| peer.identity())
}

impl NotificationSettingsView {
    pub fn new(tables: &Tables, ids: BTreeSet<PeerId>) -> Self {
        let settings = load(&ids, |id| tables.peers.notifications.effective(identity(tables, id)));
        Self { ids, settings }
    }

    pub fn settings(&self) -> &PeerMap<Object> {
        &self.settings
    }
}

impl View for NotificationSettingsView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let changed = &changes.peers.notifications.settings;
        let mut updated = false;
        for id in self.ids.iter().filter(|_| !changed.is_empty()) {
            if let Some((_, settings)) = changed.get(&identity(tables, *id)) {
                self.settings.insert(*id, settings.clone());
                updated = true;
            }
        }
        updated
    }
}

pub struct PendingNotificationSettingsView {
    settings: PeerMap<Object>,
}

impl PendingNotificationSettingsView {
    pub fn new(tables: &Tables) -> Self {
        let notifications = &tables.peers.notifications;
        let peers = notifications.pending_peers().into_iter().collect();
        Self { settings: load(&peers, |id| notifications.get(id).pending) }
    }

    pub fn settings(&self) -> &PeerMap<Object> {
        &self.settings
    }
}

impl View for PendingNotificationSettingsView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut updated = false;
        for id in &changes.peers.notifications.pending {
            updated |= match tables.peers.notifications.get(*id).pending {
                Some(settings) => {
                    self.settings.insert(*id, settings);
                    true
                }
                None => self.settings.remove(id).is_some(),
            };
        }
        updated
    }
}

pub struct NotificationTimestampView {
    earliest: Option<i32>,
}

impl NotificationTimestampView {
    pub fn new(tables: &Tables) -> Self {
        Self { earliest: tables.peers.notifications.earliest_timestamp() }
    }

    pub fn earliest(&self) -> Option<i32> {
        self.earliest
    }
}

impl View for NotificationTimestampView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_changed = !changes.peers.notifications.timestamps.is_empty();
        is_changed && assign(&mut self.earliest, tables.peers.notifications.earliest_timestamp())
    }
}

pub struct PeerTimeoutView {
    earliest: Option<(PeerId, u32)>,
}

impl PeerTimeoutView {
    pub fn new(tables: &Tables) -> Self {
        Self { earliest: tables.peers.earliest_timeout() }
    }

    pub fn earliest(&self) -> Option<(PeerId, u32)> {
        self.earliest
    }
}

impl View for PeerTimeoutView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        changes.peers.timeouts && assign(&mut self.earliest, tables.peers.earliest_timeout())
    }
}

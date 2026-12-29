use std::collections::{BTreeMap, BTreeSet};

use crate::chat_commit::MovedChats;
use crate::chat_list::{GroupId, ROOT_GROUP};
use crate::host::{Object, Peer};
use crate::ids::PeerId;
use crate::postbox::{Changes, Tables};
use crate::read_states::{is_marked_unread, is_unread, unread_count, PeerReadStates, ReadPosition, ReadState};
use crate::threads::ThreadsSummary;
use crate::unread_counters::{UnreadCount, UnreadCounts, UnreadTotals};

#[derive(Clone, Copy, Default, PartialEq, Eq)]
struct Unread {
    count: i32,
    is_unread: bool,
    is_marked: bool,
}

impl Unread {
    fn new(states: &PeerReadStates) -> Self {
        Self { count: unread_count(states), is_unread: is_unread(states), is_marked: is_marked_unread(states) }
    }

    fn messages(self) -> i32 {
        if self.is_marked && self.count == 0 {
            1
        } else {
            self.count
        }
    }

    fn total(self) -> UnreadCount {
        UnreadCount { messages: self.messages(), chats: i32::from(self.is_unread) }
    }
}

fn single_bits(tags: i32) -> impl Iterator<Item = i32> {
    (0..31).map(|bit| 1 << bit).filter(move |tag| tags & tag != 0)
}

fn thread_states(summary: Option<ThreadsSummary>) -> PeerReadStates {
    let count = i32::from(summary.is_some_and(|summary| summary.has_unmuted_unread));
    let position = ReadPosition::Ids { incoming: 0, outgoing: 1, known: 0 };
    PeerReadStates::from([(0, ReadState { position, count, is_marked_unread: false })])
}

impl Tables {
    pub(crate) fn peer_object(&self, peer: PeerId) -> Option<(Object, Peer)> {
        let object = self.peers.peers.get(peer)?;
        let peer = self.peers.host().peer(&object);
        Some((object, peer))
    }

    pub(crate) fn shows_as_regular_chat(&self, peer: PeerId) -> bool {
        self.peers.cached_data.get(peer).is_some_and(|data| self.peers.host().shows_as_regular_chat(&data))
    }

    pub fn is_silenced(&self, peer: &[u8], settings: Option<&Object>) -> bool {
        let host = self.peers.host();
        let is_silenced = !host.counts_by_default(&self.preferences, peer);
        settings.map_or(is_silenced, |settings| host.is_silenced(settings, is_silenced))
    }

    fn updated_peers(&self) -> BTreeMap<PeerId, [Option<(Object, bool)>; 2]> {
        let contacts = self.peers.updated_contacts();
        let mut updated = self.peers.peers.updated();
        for contact in contacts.keys() {
            let overriding = self
                .peers
                .associated(*contact)
                .into_iter()
                .filter(|peer| self.peers.peer(*peer).is_some_and(|peer| peer.associated_overrides_identity));
            for peer in overriding.chain([*contact]) {
                updated.entry(peer).or_insert_with(|| self.peers.peers.get(peer));
            }
        }
        let state = |(id, previous): (PeerId, Option<Object>)| {
            let (object, peer) = self.peer_object(id)?;
            let identity = peer.identity();
            let is_contact = self.peers.is_contact(identity);
            let was_contact = contacts.get(&identity).map_or(is_contact, |is_contact| !is_contact);
            Some((id, [previous.map(|previous| (previous, was_contact)), Some((object, is_contact))]))
        };
        updated.into_iter().filter_map(state).collect()
    }

    fn thread_use_changes(&self, changes: &Changes) -> BTreeMap<PeerId, bool> {
        let host = self.peers.host();
        let updated = self.peers.peers.updated();
        let uses_threads =
            |object: &Object, associated: Option<Object>| host.counts_threads(object, associated.as_deref());
        let mut result = BTreeMap::new();
        for (id, previous) in &updated {
            let Some((previous, (object, peer))) = previous.as_ref().zip(self.peer_object(*id)) else { continue };
            let previous_associated = host.peer(previous).associated.and_then(|associated| {
                updated.get(&associated).cloned().flatten().or_else(|| self.peers.peers.get(associated))
            });
            let associated = peer.associated.and_then(|associated| self.peers.peers.get(associated));
            let is_regular = self.shows_as_regular_chat(*id);
            let was = uses_threads(previous, previous_associated) && !is_regular;
            let is = uses_threads(&object, associated) && !is_regular;
            if was != is {
                result.insert(*id, is);
            }
        }
        for (id, (previous, data)) in &changes.peers.cached_data {
            if result.contains_key(id) || !self.counts_threads(*id) {
                continue;
            }
            let was = !previous.as_ref().is_some_and(|previous| host.shows_as_regular_chat(previous));
            let is = !host.shows_as_regular_chat(data);
            if was != is {
                result.insert(*id, is);
            }
        }
        result
    }

    fn unmuted_changes(&self) -> BTreeMap<PeerId, bool> {
        let mut result = BTreeMap::new();
        for (id, previous) in self.peers.notifications.updated() {
            let Some(peer) = self.peers.peers.get(id) else { continue };
            let was_silenced = self.is_silenced(&peer, previous.effective());
            let is_silenced = self.is_silenced(&peer, self.peers.notifications.effective(id).as_ref());
            if was_silenced != is_silenced {
                result.insert(id, !is_silenced);
            }
        }
        result
    }

    pub(crate) fn commit_unread_counters(&self, groups: MovedChats, changes: &mut Changes) {
        let host = self.peers.host();
        let counter_tags = |peer: &Option<(Object, bool)>| {
            peer.as_ref().map_or(0, |(peer, is_contact)| host.counter_tags(peer, *is_contact))
        };
        let mut tags = BTreeMap::new();
        for (peer, states) in self.updated_peers() {
            let states = states.each_ref().map(counter_tags);
            if states[0] != states[1] {
                tags.insert(peer, states);
            }
        }
        let commit = UnreadCommit {
            tables: self,
            groups,
            tags,
            thread_uses: self.thread_use_changes(changes),
            unmuted: self.unmuted_changes(),
            read_states: self.history.read_states.altered(),
        };
        commit.run(changes);
    }

    pub fn counted_unread(&self) -> (BTreeMap<GroupId, UnreadTotals>, BTreeMap<GroupId, UnreadCounts>) {
        let mut totals: BTreeMap<GroupId, UnreadTotals> = BTreeMap::new();
        let mut summaries: BTreeMap<GroupId, UnreadCounts> = BTreeMap::new();
        for group in self.chat_list.groups().into_iter().chain([ROOT_GROUP]) {
            for id in self.chat_list.peers(group) {
                let Some((object, peer)) = self.peer_object(id) else { continue };
                let Some(states) = self.counted_states(id) else { continue };
                let Some((group, _)) = self.chat_list.listed(id) else { continue };
                let unread = Unread::new(&states);
                let identity = peer.identity();
                let tags = self.peers.host().counter_tags(&object, self.peers.is_contact(identity));
                let is_silenced = self.is_silenced(&object, self.peers.notifications.effective(identity).as_ref());
                let totals = totals.entry(group).or_default();
                for counts in
                    [Some(&mut totals.all), (!is_silenced).then_some(&mut totals.unmuted)].into_iter().flatten()
                {
                    for tag in single_bits(tags) {
                        let count = counts.entry(tag).or_default();
                        count.add(unread.count, i32::from(unread.is_unread));
                        if unread.is_marked {
                            count.messages = count.messages.max(1);
                        }
                    }
                }
                add_states(summaries.entry(group).or_default(), &states);
            }
        }
        (totals, summaries)
    }

    pub(crate) fn reindex_unread_counters(&self, changes: &mut Changes) {
        let (mut totals, mut summaries) = self.counted_unread();
        for group in self.unread.groups_with_totals().into_iter().chain(totals.keys().copied()).collect::<BTreeSet<_>>()
        {
            self.unread.set_totals(group, totals.remove(&group).unwrap_or_default(), &mut changes.unread);
        }
        for group in
            self.unread.groups_with_summaries().into_iter().chain(summaries.keys().copied()).collect::<BTreeSet<_>>()
        {
            self.unread.set_summary(group, summaries.remove(&group).unwrap_or_default(), &mut changes.unread);
        }
    }

    pub fn counted_group_summary(&self, group: GroupId) -> UnreadCounts {
        let mut summary = UnreadCounts::new();
        for id in self.chat_list.peers(group).into_iter().filter(|id| id.namespace != PeerId::MAX.namespace) {
            let is_listed = self.chat_list.listed(id).is_some_and(|(other, _)| other == group);
            if let Some(states) = self.counted_states(id).filter(|_| is_listed && self.peers.peers.get(id).is_some()) {
                add_states(&mut summary, &states);
            }
        }
        summary
    }

    pub(crate) fn recalculate_group_summary(&self, group: GroupId, changes: &mut Changes) {
        let summary = self.counted_group_summary(group);
        self.unread.set_summary(group, summary.clone(), &mut changes.unread);
        changes.unread.summaries.insert(group, summary);
    }

    fn counted_states(&self, peer: PeerId) -> Option<PeerReadStates> {
        if self.counts_threads(peer) {
            Some(thread_states(self.threads.summary(peer)))
        } else {
            self.history.read_states.get(peer)
        }
    }
}

fn add_states(summary: &mut UnreadCounts, states: &PeerReadStates) {
    for (namespace, state) in states {
        let count = summary.entry(*namespace).or_default();
        if state.count > 0 {
            count.chats += 1;
            count.messages = count.messages.wrapping_add(state.count);
        }
    }
}

struct UnreadCommit<'a> {
    tables: &'a Tables,
    groups: MovedChats,
    tags: BTreeMap<PeerId, [i32; 2]>,
    thread_uses: BTreeMap<PeerId, bool>,
    unmuted: BTreeMap<PeerId, bool>,
    read_states: BTreeMap<PeerId, PeerReadStates>,
}

impl UnreadCommit<'_> {
    fn altered_peers(&self, changes: &Changes) -> BTreeSet<PeerId> {
        let mut altered: BTreeSet<PeerId> = self.read_states.keys().copied().collect();
        altered.extend(changes.threads.previous_summaries.keys());
        altered.extend(self.groups.keys());
        altered.extend(self.unmuted.keys());
        altered.extend(changes.peers.cached_data.keys());
        altered.extend(self.tags.keys());
        altered.extend(self.thread_uses.keys());
        let mut related = Vec::new();
        for id in &altered {
            if let Some(peer) = self.tables.peers.peer(*id) {
                related.extend(peer.associated);
                related.extend(self.tables.peers.associated(*id).first());
            }
        }
        altered.extend(related);
        altered
    }

    fn states(&self, peer: PeerId, changes: &Changes) -> [PeerReadStates; 2] {
        let tables = self.tables;
        let counts_threads = tables.counts_threads(peer) && !tables.shows_as_regular_chat(peer);
        let counted_threads = self.thread_uses.get(&peer).map_or(counts_threads, |uses_threads| !uses_threads);
        let read_states = || tables.history.read_states.get(peer).unwrap_or_default();
        let current = if counts_threads { thread_states(tables.threads.summary(peer)) } else { read_states() };
        let previous = if counted_threads {
            let previous = changes.threads.previous_summaries.get(&peer).copied();
            thread_states(previous.or_else(|| tables.threads.summary(peer)))
        } else {
            self.read_states.get(&peer).cloned().unwrap_or_else(read_states)
        };
        [previous, current]
    }

    fn run(&self, changes: &mut Changes) {
        let tables = self.tables;
        let mut totals: BTreeMap<GroupId, UnreadTotals> = BTreeMap::new();
        let mut summaries: BTreeMap<GroupId, UnreadCounts> = BTreeMap::new();
        for id in self.altered_peers(changes) {
            let Some((object, peer)) = tables.peer_object(id) else { continue };
            let current = tables.chat_list.listed(id).map(|(group, _)| group);
            let [previous_group, group] = self.groups.get(&id).copied().unwrap_or([current; 2]);
            let states = self.states(id, changes);
            let identity = peer.identity();
            let participation = self.unmuted.get(&id).or_else(|| self.unmuted.get(&identity));
            let settings = tables.peers.notifications.effective(identity);
            let is_silenced = participation.is_none() && tables.is_silenced(&object, settings.as_ref());
            let tags = tables.peers.host().counter_tags(&object, tables.peers.is_contact(identity));
            let changed_tags = self.tags.get(&id).copied().unwrap_or([0; 2]);
            let kept_tags = tags & !(changed_tags[0] | changed_tags[1]);

            for changed in BTreeSet::from([previous_group, group]).into_iter().flatten() {
                let empty = PeerReadStates::new();
                let was_listed = previous_group == Some(changed);
                let is_listed = group == Some(changed);
                let previous = if was_listed { &states[0] } else { &empty };
                let current = if is_listed { &states[1] } else { &empty };
                let all = [Unread::new(previous), Unread::new(current)];
                let unmuted = [
                    if is_silenced || participation == Some(&true) { Unread::default() } else { all[0] },
                    if is_silenced || participation == Some(&false) { Unread::default() } else { all[1] },
                ];
                let totals = totals.entry(changed).or_insert_with(|| tables.unread.totals(changed));
                for (counts, unread) in [(&mut totals.all, all), (&mut totals.unmuted, unmuted)] {
                    let [previous, current] = unread.map(Unread::total);
                    for tag in single_bits(changed_tags[0]) {
                        counts.entry(tag).or_default().add(-previous.messages, -previous.chats);
                    }
                    for tag in single_bits(changed_tags[1]) {
                        counts.entry(tag).or_default().add(current.messages, current.chats);
                    }
                    for tag in single_bits(kept_tags) {
                        let (messages, chats) = (current.messages - previous.messages, current.chats - previous.chats);
                        counts.entry(tag).or_default().add(messages, chats);
                    }
                }

                let summary = summaries.entry(changed).or_insert_with(|| tables.unread.summary(changed));
                let is_new = is_listed && previous_group.is_none();
                for namespace in previous.keys().chain(current.keys()).collect::<BTreeSet<_>>() {
                    if is_new && tables.chat_list.validates_summaries(*namespace) {
                        tables.unread.mark_summary(changed, *namespace, true, &mut changes.unread);
                        continue;
                    }
                    let count = |states: &PeerReadStates| states.get(namespace).map_or(0, |state| state.count);
                    let (previous, current) = (count(previous), count(current));
                    let chats = i32::from(current != 0) - i32::from(previous != 0);
                    summary.entry(*namespace).or_default().add(current - previous, chats);
                }
            }
        }
        for (group, totals) in totals {
            tables.unread.set_totals(group, totals, &mut changes.unread);
        }
        for (group, summary) in summaries {
            tables.unread.set_summary(group, summary, &mut changes.unread);
        }
    }
}

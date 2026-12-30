use std::collections::{BTreeMap, BTreeSet};
use std::iter;

use crate::counters::{CounterChanges, CounterKey};
use crate::history::{HistoryTables, MessageChanges, MessageOperation, RemovedMessage};
use crate::history_counters::CountedMessage;
use crate::host::{AttributeMerge, Object};
use crate::ids::{IdRange, MediaId, MessageId, MessageIndex, PeerId};
use crate::media::MediaRow;
use crate::message::{flags, message_record, single_tags, NewMessage, StoreMessage, StoredMessage};
use crate::message_index::IndexOperation;
use crate::message_lists::{MessageList, Start};
use crate::message_tags::{GlobalTagEntry, GlobalTagOperation, LocalTagOperation};
use crate::read_states::{PeerReadStates, ReadOutcome, ReadSync};
use crate::recent_messages::uptime;
use crate::tag_summaries::{TagSummaryChanges, TagSummaryKey};
use crate::time_attributes::TimeAttribute;

type Groups = BTreeMap<MessageId, u32>;

enum MediaPlace {
    Embedded,
    Shared,
}

const REINDEXED_MESSAGES: usize = 1000;

struct Membership<'a> {
    index: MessageIndex,
    tags: u32,
    thread: Option<i64>,
    custom_tags: &'a [Vec<u8>],
}

impl<'a> From<&'a StoredMessage> for Membership<'a> {
    fn from(message: &'a StoredMessage) -> Self {
        let StoredMessage { index, tags, thread, custom_tags, .. } = message;
        Self { index: *index, tags: *tags, thread: *thread, custom_tags }
    }
}

impl<'a> From<&'a NewMessage> for Membership<'a> {
    fn from(message: &'a NewMessage) -> Self {
        let NewMessage { index, data, custom_tags, .. } = message;
        Self { index: *index, tags: data.tags, thread: data.thread, custom_tags }
    }
}

impl<'a> Membership<'a> {
    fn spaces(&self) -> Vec<Space<'a>> {
        let mut spaces = Vec::new();
        for custom_tag in iter::once(None).chain(self.custom_tags.iter().map(|tag| Some(tag.as_slice()))) {
            for thread in iter::once(None).chain(self.thread.map(Some)) {
                spaces.push(Space { thread, tag: None, custom_tag });
                spaces.extend(single_tags(self.tags).map(|tag| Space { thread, tag: Some(tag), custom_tag }));
            }
        }
        spaces
    }
}

struct Space<'a> {
    thread: Option<i64>,
    tag: Option<u32>,
    custom_tag: Option<&'a [u8]>,
}

impl Space<'_> {
    fn summary_key(&self, id: MessageId) -> TagSummaryKey {
        TagSummaryKey {
            peer: id.peer,
            namespace: id.namespace,
            tag: self.tag.unwrap_or(0),
            thread: self.thread,
            custom_tag: self.custom_tag.map(<[u8]>::to_vec),
        }
    }
}

#[derive(Default)]
struct PeerWork {
    added: BTreeSet<MessageIndex>,
    states: Option<PeerReadStates>,
    needs_validation: bool,
    counter_keys: Vec<CounterKey>,
    replaced: BTreeMap<MessageId, (Option<i64>, i32)>,
}

impl PeerWork {
    fn note(&mut self, outcome: ReadOutcome) {
        self.states = outcome.states.or(self.states.take());
        self.needs_validation |= outcome.needs_validation;
    }
}

pub(crate) fn by_peer<T>(items: impl IntoIterator<Item = T>, peer: impl Fn(&T) -> PeerId) -> BTreeMap<PeerId, Vec<T>> {
    let mut result: BTreeMap<PeerId, Vec<T>> = BTreeMap::new();
    for item in items {
        result.entry(peer(&item)).or_default().push(item);
    }
    result
}

fn count_ids(ids: impl IntoIterator<Item = MediaId>) -> BTreeMap<MediaId, usize> {
    let mut counts = BTreeMap::new();
    ids.into_iter().for_each(|id| *counts.entry(id).or_default() += 1);
    counts
}

fn replaced_ids(operations: &[IndexOperation]) -> BTreeSet<MessageId> {
    let (mut removed, mut inserted) = (BTreeSet::new(), BTreeSet::new());
    for operation in operations {
        match operation {
            IndexOperation::Remove(index) => removed.insert(index.id),
            IndexOperation::Insert(message) => inserted.insert(message.index.id),
            _ => false,
        };
    }
    removed.retain(|id| inserted.contains(id));
    removed
}

impl HistoryTables {
    fn store(&self, message: &StoredMessage) {
        if let Some(unique_id) = message.unique_id {
            self.unique_ids.set(unique_id, message.index.id);
        }
        self.value_box.set(self.spec, &self.key(message.index), &message_record::encode(message));
    }

    fn add_to(&self, index: MessageIndex, space: &Space, is_new: bool, changes: &mut TagSummaryChanges) {
        if let Some(list) = self.space_list(index.id, space) {
            list.add(index);
        }
        self.note_thread_change(index.id.peer, space);
        if self.is_counted(space) {
            self.summaries.add(&space.summary_key(index.id), index.id.id, is_new, changes);
        }
    }

    fn remove_from(&self, index: MessageIndex, space: &Space, changes: &mut TagSummaryChanges) {
        if let Some(list) = self.space_list(index.id, space) {
            list.remove(index);
        }
        self.note_thread_change(index.id.peer, space);
        if self.is_counted(space) {
            self.summaries.remove(&space.summary_key(index.id), changes);
        }
    }

    fn note_thread_change(&self, peer: PeerId, space: &Space) {
        if let Space { thread: Some(thread), tag: None, custom_tag: None } = *space {
            self.lists.note_thread_change(peer, thread);
        }
    }

    fn is_counted(&self, space: &Space) -> bool {
        space.tag.is_none_or(|tag| self.seed.summary_tags & tag == tag)
    }

    fn space_list(&self, id: MessageId, space: &Space) -> Option<MessageList> {
        let Space { thread, tag, custom_tag } = *space;
        match custom_tag {
            Some(custom_tag) => Some(self.custom_list(id.peer, id.namespace, thread, custom_tag, tag)),
            None if (thread, tag) == (None, None) => None,
            None => Some(self.list(id.peer, id.namespace, thread, tag)),
        }
    }

    fn regroup_after(&self, index: MessageIndex, from: u32, to: u32, groups: &mut Groups) {
        let mut last = index;
        while let Some(mut message) = self.near(last, true).filter(|message| message.group_stable_id == Some(from)) {
            last = message.index;
            message.group_stable_id = Some(to);
            self.store(&message);
            groups.insert(last.id, to);
        }
    }

    fn join_groups(&self, index: MessageIndex, groups: &mut Groups) {
        let (Some(lower), Some(upper)) = (self.near(index, false), self.near(index, true)) else { return };
        if let (Some(group), Some(other)) = (lower.group_stable_id, upper.group_stable_id) {
            if group != other && lower.grouping_key == upper.grouping_key {
                self.regroup_after(index, other, group, groups);
            }
        }
    }

    fn group_for(&self, index: MessageIndex, key: Option<i64>, groups: &mut Groups) -> Option<u32> {
        let (lower, upper) = (self.near(index, false), self.near(index, true));
        let Some(key) = key else {
            if let (
                Some(StoredMessage { group_stable_id: Some(lower), .. }),
                Some(StoredMessage { group_stable_id: Some(upper), .. }),
            ) = (lower, upper)
            {
                if lower == upper {
                    self.regroup_after(index, lower, self.metadata.next_stable_id(), groups);
                }
            }
            return None;
        };
        let grouped = |message: Option<StoredMessage>| {
            message.and_then(|message| Some((message.grouping_key? == key, message.group_stable_id?)))
        };
        match (grouped(lower), grouped(upper)) {
            (Some((true, group)), _) | (_, Some((true, group))) => Some(group),
            (Some((false, lower)), Some((false, upper))) if lower == upper => {
                let group = self.metadata.next_stable_id();
                self.regroup_after(index, lower, self.metadata.next_stable_id(), groups);
                Some(group)
            }
            _ => Some(self.metadata.next_stable_id()),
        }
    }

    fn unembed(&self, index: MessageIndex, id: MediaId) -> Option<Object> {
        let mut message = self.get(index)?;
        let position = message.embedded_media.iter().rposition(|media| self.media_id(media) == Some(id))?;
        let media = message.embedded_media.remove(position);
        message.embedded_media.retain(|media| self.media_id(media) != Some(id));
        message.referenced_media.push(id);
        self.store(&message);
        Some(media)
    }

    fn place_media(&self, id: MediaId, index: MessageIndex) -> MediaPlace {
        match self.media.get(id) {
            Some(MediaRow::Shared { media, references }) => {
                self.media.set(id, &MediaRow::Shared { media, references: references.saturating_add(1) });
                MediaPlace::Shared
            }
            Some(MediaRow::Embedded(owner)) if owner == index => MediaPlace::Embedded,
            Some(MediaRow::Embedded(owner)) => {
                if let Some(media) = self.unembed(owner, id) {
                    self.media.set(id, &MediaRow::Shared { media, references: 2 });
                }
                MediaPlace::Shared
            }
            None => {
                self.media.set(id, &MediaRow::Embedded(index));
                MediaPlace::Embedded
            }
        }
    }

    fn release_media(&self, id: MediaId) -> Option<MessageIndex> {
        match self.media.get(id)? {
            MediaRow::Shared { media, references } => {
                let references = references - 1;
                if references <= 0 {
                    self.media.remove(id);
                } else {
                    self.media.set(id, &MediaRow::Shared { media, references });
                }
                None
            }
            MediaRow::Embedded(index) => {
                self.media.remove(id);
                Some(index)
            }
        }
    }

    fn update_embedded_media(
        &self,
        index: MessageIndex,
        changes: &mut MessageChanges,
        update: impl Fn(Vec<Object>) -> Vec<Object>,
    ) {
        let Some(previous) = self.get(index) else { return };
        let message = StoredMessage { embedded_media: update(previous.embedded_media.clone()), ..previous.clone() };
        let is_same = |(first, second): (&Object, &Object)| self.host.is_same_media(first, second);
        let (old, new) = (&previous.embedded_media, &message.embedded_media);
        if old.len() == new.len() && old.iter().zip(new).all(is_same) {
            return;
        }
        self.store(&message);
        self.recount_media(&previous, &message, &mut changes.counters);
        let operation = MessageOperation::UpdateEmbeddedMedia(index, message.embedded_media);
        changes.add_operation(index.id.peer, operation);
    }

    fn write_media(&self, id: MediaId, media: &Object, changes: &mut MessageChanges) {
        let Some(new_id) = self.media_id(media) else { return };
        match self.media.get(id) {
            Some(MediaRow::Shared { references, .. }) => {
                if id != new_id {
                    self.media.remove(id);
                }
                self.media.set(new_id, &MediaRow::Shared { media: media.clone(), references });
            }
            Some(MediaRow::Embedded(index)) => self.update_embedded_media(index, changes, |previous| {
                let replaced = |item: Object| if self.media_id(&item) == Some(id) { media.clone() } else { item };
                previous.into_iter().map(replaced).collect()
            }),
            None => {}
        }
    }

    pub fn update_media(
        &self,
        id: MediaId,
        media: Option<&Object>,
        changes: &mut MessageChanges,
    ) -> Option<MessageIndex> {
        let (owner, previous) = self.placed_media(id)?;
        if let Some(media) = media {
            if self.host.is_same_media(&previous, media) {
                return None;
            }
            self.write_media(id, media, changes);
            changes.media.insert(id, Some(media.clone()));
            return owner;
        }
        changes.media.remove(&id);
        let owner = self.release_media(id)?;
        self.update_embedded_media(owner, changes, |mut media| {
            media.retain(|media| self.media_id(media) != Some(id));
            media
        });
        Some(owner)
    }

    pub fn store_media(&self, media: &Object) {
        if let Some(id) = self.media_id(media).filter(|id| self.placed_media(*id).is_none()) {
            self.media.set(id, &MediaRow::Shared { media: media.clone(), references: 2 });
        }
    }

    fn index_text(&self, message: &NewMessage) {
        let mut text = message.data.text.clone();
        for media in &message.media {
            if let Some(indexable) = self.host.media(media).indexable_text {
                text.push(' ');
                text.push_str(&indexable);
            }
        }
        self.text_index.add(message.index.id, &text, message.data.tags);
    }

    fn has_text_index(&self, peer: PeerId) -> bool {
        self.seed.text_index_namespaces.contains(&peer.namespace)
    }

    fn time_attributes(&self, attributes: &[Object]) -> Vec<(u16, i32)> {
        attributes.iter().filter_map(|attribute| self.host.attribute(attribute).timestamp).collect()
    }

    fn insert_row(
        &self,
        message: NewMessage,
        refreshed: &mut BTreeMap<MediaId, Object>,
        groups: &mut Groups,
    ) -> StoredMessage {
        let index = message.index;
        let group = self.group_for(index, message.data.grouping_key, groups);
        let stable_id = message.stable_id.unwrap_or_else(|| self.metadata.next_stable_id());
        if self.has_text_index(index.id.peer) {
            self.index_text(&message);
        }
        let (mut embedded_media, mut referenced_media) = (Vec::new(), Vec::new());
        for media in message.media {
            let info = self.host.media(&media);
            match info.id.map(|id| (id, self.place_media(id, index))) {
                Some((id, MediaPlace::Shared)) => {
                    referenced_media.push(id);
                    if info.is_likely_to_be_updated {
                        refreshed.insert(id, media);
                    }
                }
                _ => embedded_media.push(media),
            }
        }
        let stored = StoredMessage {
            index,
            stable_id,
            group_stable_id: group,
            embedded_media,
            referenced_media,
            custom_tags: message.custom_tags,
            ..message.data.into_record()
        };
        self.store(&stored);
        stored
    }

    fn insert(
        &self,
        message: NewMessage,
        refreshed: &mut BTreeMap<MediaId, Object>,
        groups: &mut Groups,
        changes: &mut MessageChanges,
    ) -> StoredMessage {
        let message = self.insert_row(message, refreshed, groups);
        let id = message.index.id;
        if flags::is_unsent(message.flags) {
            self.unsent.add(id, &mut changes.unsent);
        }
        if flags::is_failed(message.flags) {
            self.failed.add(id);
        }
        for space in Membership::from(&message).spaces() {
            self.add_to(message.index, &space, true, &mut changes.summaries);
        }
        for tag in single_tags(message.global_tags) {
            if self.global_tags.add_message(tag, message.index) {
                changes.global_tags.push(GlobalTagOperation::InsertMessage(tag, message.clone().into()));
            }
        }
        self.local_tags.set(id, message.local_tags, 0, &mut changes.local_tags);
        for (tag, timestamp) in self.time_attributes(&message.attributes) {
            self.time_attributes.set(TimeAttribute { tag, timestamp, id }, &mut changes.time_attributes);
        }
        message
    }

    fn remove(
        &self,
        index: MessageIndex,
        kept_actions: &BTreeSet<MessageId>,
        changes: &mut MessageChanges,
    ) -> Option<StoredMessage> {
        let message = self.stored(index)?;
        let id = index.id;
        for media in &message.embedded_media {
            if let Some(id) = self.media_id(media) {
                self.media.remove(id);
            }
        }
        if flags::is_unsent(message.flags) {
            self.unsent.remove(id, &mut changes.unsent);
        }
        if flags::is_failed(message.flags) {
            self.failed.remove(id);
        }
        if let Some(unique_id) = message.unique_id {
            self.unique_ids.remove(id.peer, unique_id);
        }
        if !kept_actions.contains(&id) {
            self.pending_actions.remove_message(id, &mut changes.pending_actions);
        }
        for space in Membership::from(&message).spaces() {
            self.remove_from(index, &space, &mut changes.summaries);
        }
        single_tags(message.global_tags).for_each(|tag| self.global_tags.remove(tag, index));
        self.local_tags.set(id, 0, message.local_tags, &mut changes.local_tags);
        for (tag, _) in self.time_attributes(&message.attributes) {
            self.time_attributes.remove(tag, id, &mut changes.time_attributes);
        }
        for media in &message.referenced_media {
            self.release_media(*media);
        }
        self.value_box.remove(self.spec, &self.key(index), true);
        Some(message)
    }

    fn update_lists(&self, previous: &StoredMessage, message: &NewMessage, changes: &mut TagSummaryChanges) {
        let (old, new) = (Membership::from(previous), Membership::from(message));
        let is_moved = (old.index, old.thread) != (new.index, new.thread);
        let has_other_tags = is_moved || old.tags != new.tags;
        let has_other_custom_tags = has_other_tags || old.custom_tags != new.custom_tags;
        let is_affected = |space: &Space| match (space.tag, space.custom_tag) {
            (_, Some(_)) => has_other_custom_tags,
            (Some(_), None) => has_other_tags,
            (None, None) => is_moved,
        };
        old.spaces().iter().filter(|space| is_affected(space)).for_each(|space| {
            self.remove_from(old.index, space, changes);
        });
        new.spaces().iter().filter(|space| is_affected(space)).for_each(|space| {
            self.add_to(new.index, space, false, changes);
        });
    }

    pub fn index_custom_tag(
        &self,
        peer: PeerId,
        thread: Option<i64>,
        custom_tag: &[u8],
        changes: &mut TagSummaryChanges,
    ) {
        if !self.metadata.mark_custom_tag_reindexed(peer, thread, self.holes.custom_tag_id(custom_tag)) {
            return;
        }
        let indices = self.custom_list(peer, 0, thread, custom_tag, None).later(Start::EDGE, REINDEXED_MESSAGES);
        for message in indices.into_iter().filter_map(|index| self.get(index)) {
            for tag in single_tags(message.tags) {
                if !self.custom_list(peer, 0, thread, custom_tag, Some(tag)).contains(message.index) {
                    let space = Space { thread, tag: Some(tag), custom_tag: Some(custom_tag) };
                    self.add_to(message.index, &space, true, changes);
                }
            }
        }
    }

    fn update_time_attributes(
        &self,
        previous: &StoredMessage,
        id: MessageId,
        attributes: &[Object],
        changes: &mut MessageChanges,
    ) {
        let old_id = previous.index.id;
        let old: BTreeMap<u16, i32> = self.time_attributes(&previous.attributes).into_iter().collect();
        let new = self.time_attributes(attributes);
        let operations = &mut changes.time_attributes;
        if old_id != id {
            old.keys().for_each(|tag| self.time_attributes.remove(*tag, old_id, operations));
        }
        for (tag, timestamp) in &new {
            let is_changed = old_id != id || old.get(tag) != Some(timestamp);
            if is_changed && old_id == id {
                self.time_attributes.remove(*tag, id, operations);
            }
            if is_changed {
                self.time_attributes.set(TimeAttribute { tag: *tag, timestamp: *timestamp, id }, operations);
            }
        }
        if old_id == id {
            let dropped = old.keys().filter(|tag| new.iter().all(|(other, _)| other != *tag));
            dropped.for_each(|tag| self.time_attributes.remove(*tag, id, operations));
        }
    }

    fn update_local_tags(&self, previous: &StoredMessage, id: MessageId, tags: u32, changes: &mut MessageChanges) {
        let (old_id, old_tags) = (previous.index.id, previous.local_tags);
        let operations = &mut changes.local_tags;
        if old_id != id && (old_tags | tags) != 0 {
            self.local_tags.set(old_id, 0, old_tags, operations);
            self.local_tags.set(id, tags, 0, operations);
        } else if old_tags != tags {
            self.local_tags.set(id, tags, old_tags, operations);
        } else {
            operations.extend(single_tags(tags).map(|tag| LocalTagOperation::Update(tag, id)));
        }
    }

    fn update_state_lists(&self, previous: &StoredMessage, message: &NewMessage, changes: &mut MessageChanges) {
        let (old, new) = (previous, &message.data);
        let (old_id, id) = (previous.index.id, message.index.id);
        if let Some(unique_id) = old.unique_id.filter(|_| old.unique_id != new.unique_id) {
            self.unique_ids.remove(id.peer, unique_id);
        }
        let is_moved = previous.index != message.index;
        let (was_unsent, is_unsent) = (flags::is_unsent(old.flags), flags::is_unsent(new.flags));
        if was_unsent && (!is_unsent || is_moved) {
            self.unsent.remove(old_id, &mut changes.unsent);
        }
        if is_unsent && (!was_unsent || is_moved) {
            self.unsent.add(id, &mut changes.unsent);
        }
        let (was_failed, is_failed) = (flags::is_failed(old.flags), flags::is_failed(new.flags));
        if was_failed && (!is_failed || old_id != id) {
            self.failed.remove(old_id);
        }
        if is_failed && (!was_failed || old_id != id) {
            self.failed.add(id);
        }
        let is_text_changed = old_id != id || old.text != new.text || old.tags != new.tags;
        if is_text_changed && self.has_text_index(id.peer) {
            self.text_index.remove([old_id]);
            self.index_text(message);
        }
    }

    fn update(
        &self,
        index: MessageIndex,
        message: NewMessage,
        keeps_local_tags: bool,
        changes: &mut MessageChanges,
    ) -> Option<(StoredMessage, RemovedMessage)> {
        let previous = StoredMessage { index, ..self.get(index)? };
        let embedded: Vec<_> = previous.embedded_media.iter().filter_map(|media| self.media_id(media)).collect();
        let media_ids: Vec<_> = message.media.iter().map(|media| self.media_id(media)).collect();
        let keeps_media = index == message.index
            && count_ids(embedded.iter().chain(&previous.referenced_media).copied())
                == count_ids(media_ids.iter().copied().flatten());
        if !keeps_media {
            embedded.iter().for_each(|id| self.media.remove(*id));
            for id in &previous.referenced_media {
                self.release_media(*id);
            }
        }
        self.value_box.remove(self.spec, &self.key(index), true);
        self.update_lists(&previous, &message, &mut changes.summaries);
        self.update_state_lists(&previous, &message, changes);
        let NewMessage { index: new_index, mut data, custom_tags, media, .. } = message;
        let merge = AttributeMerge {
            previous_attributes: &previous.attributes,
            previous_text: &previous.text,
            text: &data.text,
        };
        self.host.merge_attributes(&mut data.attributes, &merge);
        if keeps_local_tags {
            data.local_tags = previous.local_tags;
        }
        self.update_local_tags(&previous, new_index.id, data.local_tags, changes);
        self.update_time_attributes(&previous, new_index.id, &data.attributes, changes);
        if previous.global_tags != 0 {
            single_tags(previous.global_tags).for_each(|tag| self.global_tags.remove(tag, index));
            changes.global_tags.push(GlobalTagOperation::Remove(vec![(previous.global_tags, index)]));
        }
        let global_tags: Vec<_> =
            single_tags(data.global_tags).filter(|tag| self.global_tags.add_message(*tag, new_index)).collect();
        let mut stored = StoredMessage {
            index: new_index,
            stable_id: previous.stable_id,
            stable_version: previous.stable_version.wrapping_add(1),
            group_stable_id: previous.group_stable_id,
            custom_tags,
            ..data.into_record()
        };
        let mut refreshed = Vec::new();
        for (media, id) in media.into_iter().zip(media_ids) {
            let Some(id) = id else {
                stored.embedded_media.push(media);
                continue;
            };
            let is_kept = keeps_media && previous.referenced_media.contains(&id) && self.media.shared(id).is_some();
            if !is_kept {
                if let MediaPlace::Embedded = self.place_media(id, new_index) {
                    stored.embedded_media.push(media);
                    continue;
                }
            }
            stored.referenced_media.push(id);
            if self.media.shared(id).is_some_and(|current| !self.host.is_same_media(&current, &media)) {
                refreshed.push((id, media));
            }
        }
        self.store(&stored);
        for (id, media) in refreshed {
            self.update_media(id, Some(&media), changes);
        }
        let inserted = global_tags.into_iter().map(|tag| GlobalTagOperation::InsertMessage(tag, stored.clone().into()));
        changes.global_tags.extend(inserted);
        Some((stored, RemovedMessage { index, tags: previous.tags, thread: previous.thread }))
    }

    fn update_timestamp(&self, index: MessageIndex, timestamp: i32, changes: &mut MessageChanges) {
        let Some(previous) = self.get(index) else { return };
        let media = self.message_media(&previous);
        let moved = MessageIndex { id: index.id, timestamp };
        let (tags, custom_tags) = (previous.global_tags, previous.custom_tags.clone());
        let message = NewMessage { index: moved, stable_id: None, data: previous.into(), custom_tags, media };
        let start = changes.global_tags.len();
        self.update(index, message, false, changes);
        let kept = changes.global_tags[start..].iter().fold(0, |tags, operation| match operation {
            GlobalTagOperation::InsertMessage(tag, _) => tags | tag,
            _ => tags,
        });
        if tags != 0 && kept == tags {
            changes.global_tags.truncate(start);
            changes.global_tags.push(GlobalTagOperation::UpdateTimestamp(tags, index, timestamp));
        }
    }

    fn removal_runs(&self, mut indices: Vec<MessageIndex>) -> Vec<Vec<MessageIndex>> {
        indices.sort();
        let mut runs: Vec<Vec<MessageIndex>> = Vec::new();
        for index in indices {
            let joins = |run: &Vec<MessageIndex>| {
                let last = run[run.len() - 1];
                let end = self.key(last).predecessor();
                let mut is_next = true;
                self.value_box.range_keys(self.spec, &self.key(index), &end, 1, |key| {
                    is_next = *key == *self.key(last);
                    false
                });
                is_next
            };
            match runs.last_mut().filter(|run| joins(run)) {
                Some(run) => run.push(index),
                None => runs.push(vec![index]),
            }
        }
        runs
    }

    fn commit_removed(
        &self,
        peer: PeerId,
        removed: Vec<MessageIndex>,
        kept_actions: &BTreeSet<MessageId>,
        work: &mut PeerWork,
        changes: &mut MessageChanges,
    ) {
        let in_chat = |index: &&MessageIndex| self.seed.chat_namespaces.contains(&index.id.namespace);
        let chat_messages: Vec<_> = removed.iter().filter(in_chat).copied().collect();
        if !chat_messages.is_empty() {
            work.note(self.read_states.delete(peer, &chat_messages, |indices| self.incoming_among(indices)));
        }
        if self.has_text_index(peer) {
            let stored = removed.iter().filter(|index| self.exists(**index));
            self.text_index.remove(stored.map(|index| index.id));
        }
        for run in self.removal_runs(removed) {
            let (mut rows, mut global_tags) = (Vec::new(), Vec::new());
            for index in &run {
                let message = self.remove(*index, kept_actions, changes).unwrap_or_default();
                rows.push(RemovedMessage { index: *index, tags: message.tags, thread: message.thread });
                if message.global_tags != 0 {
                    global_tags.push((message.global_tags, *index));
                }
            }
            changes.add_operation(peer, MessageOperation::Remove(rows));
            if !global_tags.is_empty() {
                changes.global_tags.push(GlobalTagOperation::Remove(global_tags));
            }
            let mut groups = Groups::new();
            self.join_groups(run[0], &mut groups);
            changes.add_groups(peer, groups);
        }
    }

    fn commit_update(
        &self,
        work: &mut PeerWork,
        index: MessageIndex,
        mut message: NewMessage,
        is_stored_again: bool,
        changes: &mut MessageChanges,
    ) -> Option<StoredMessage> {
        let (id, thread) = (message.index.id, message.data.thread);
        let kinds = self.keep_read_kinds_out(&mut message, &work.counter_keys, &mut changes.counters);
        let previous = if kinds == 0 { None } else { self.get(index) };
        let previous_kinds = previous.map_or(0, |previous| self.stored_counter_kinds(&previous));
        let (message, removed) = self.update(index, message, is_stored_again, changes)?;
        let mut counted = CountedMessage { id, kinds, thread, previous_kinds, previous_thread: removed.thread };
        if index.id != id {
            self.uncount_message(index.id, removed.thread, &work.counter_keys, &mut changes.counters);
            counted = CountedMessage { previous_kinds: 0, previous_thread: None, ..counted };
        }
        self.count_message(&counted, &work.counter_keys, &mut changes.counters);
        changes.add_operation(id.peer, MessageOperation::Remove(vec![removed]));
        changes.add_operation(id.peer, MessageOperation::Insert(message.clone().into()));
        Some(message)
    }

    fn uncount_removed(
        &self,
        work: &mut PeerWork,
        index: MessageIndex,
        is_replaced: bool,
        changes: &mut CounterChanges,
    ) {
        if work.counter_keys.is_empty() {
            return;
        }
        let message = self.get(index);
        let thread = message.as_ref().and_then(|message| message.thread);
        if is_replaced {
            let kinds = message.map_or(0, |message| self.stored_counter_kinds(&message));
            work.replaced.insert(index.id, (thread, kinds));
        } else {
            self.uncount_message(index.id, thread, &work.counter_keys, changes);
        }
    }

    fn commit_added(&self, peer: PeerId, work: &mut PeerWork) {
        let added = std::mem::take(&mut work.added);
        if !added.is_empty() {
            work.note(self.read_states.add_incoming(peer, &added));
        }
    }

    fn counts_as_unread(&self, message: &StoredMessage) -> bool {
        self.seed.chat_namespaces.contains(&message.index.id.namespace) && flags::is_incoming(message.flags)
    }

    fn apply(&self, peer: PeerId, operations: Vec<IndexOperation>, changes: &mut MessageChanges) {
        let kept_actions = replaced_ids(&operations);
        let (mut removed, mut refreshed) = (Vec::new(), BTreeMap::new());
        let mut work = PeerWork { counter_keys: self.counters.keys(peer), ..PeerWork::default() };

        for operation in operations {
            if !matches!(operation, IndexOperation::Insert(_)) {
                self.commit_added(peer, &mut work);
            }
            if !matches!(operation, IndexOperation::Remove(_)) {
                self.commit_removed(peer, std::mem::take(&mut removed), &kept_actions, &mut work, changes);
            }
            let (index, message, is_stored_again) = match operation {
                IndexOperation::Insert(mut message) => {
                    let (id, thread) = (message.index.id, message.data.thread);
                    let kinds = self.keep_read_kinds_out(&mut message, &work.counter_keys, &mut changes.counters);
                    let (previous_thread, previous_kinds) = work.replaced.remove(&id).unwrap_or_default();
                    let counted = CountedMessage { id, kinds, thread, previous_kinds, previous_thread };
                    self.count_message(&counted, &work.counter_keys, &mut changes.counters);
                    let mut groups = Groups::new();
                    let message = self.insert(message, &mut refreshed, &mut groups, changes);
                    if self.counts_as_unread(&message) {
                        work.added.insert(message.index);
                    }
                    changes.add_operation(peer, MessageOperation::Insert(message.into()));
                    changes.add_groups(peer, groups);
                    continue;
                }
                IndexOperation::InsertExisting(message) => (message.index, message, true),
                IndexOperation::Update(index, message) => (index, message, false),
                IndexOperation::Remove(index) => {
                    let is_replaced = kept_actions.contains(&index.id);
                    self.uncount_removed(&mut work, index, is_replaced, &mut changes.counters);
                    removed.push(index);
                    continue;
                }
                IndexOperation::UpdateTimestamp(index, timestamp) => {
                    self.update_timestamp(index, timestamp, changes);
                    changes.add_operation(peer, MessageOperation::UpdateTimestamp(index, timestamp));
                    continue;
                }
            };
            if let Some(message) = self.commit_update(&mut work, index, message, is_stored_again, changes) {
                if !is_stored_again && index != message.index && self.counts_as_unread(&message) {
                    removed.push(index);
                    work.added.insert(message.index);
                }
            }
        }
        self.commit_added(peer, &mut work);
        self.commit_removed(peer, removed, &kept_actions, &mut work, changes);
        if let Some(states) = work.states {
            changes.add_operation(peer, MessageOperation::UpdateReadState(states));
        }
        if work.needs_validation {
            self.read_sync.set(peer, Some(ReadSync::Validate), &mut changes.read_sync);
        }
        changes.operations.entry(peer).or_default();
        for (id, media) in &refreshed {
            self.update_media(*id, Some(media), changes);
        }
    }

    pub fn add(&self, messages: Vec<StoreMessage>, changes: &mut MessageChanges) -> BTreeMap<i64, MessageId> {
        let mut ids = BTreeMap::new();
        for (peer, messages) in by_peer(messages, |message| message.peer) {
            let messages: Vec<_> = messages.into_iter().map(|message| self.new_message(message)).collect();
            let mut operations = Vec::new();
            for message in &messages {
                ids.extend(message.data.unique_id.map(|unique_id| (unique_id, message.index.id)));
                self.global_tags.prepare(message.data.global_tags);
            }
            messages.into_iter().for_each(|message| self.index.add(message, &mut operations));
            self.apply(peer, operations, changes);
        }
        ids
    }

    pub fn replace(&self, id: MessageId, message: StoreMessage, changes: &mut MessageChanges) {
        let operations = self.index.update(id, self.new_message(message));
        self.apply(id.peer, operations, changes);
    }

    pub fn set_timestamp(&self, id: MessageId, timestamp: i32, changes: &mut MessageChanges) {
        let operations = self.index.update_timestamp(id, timestamp).into_iter().collect();
        self.apply(id.peer, operations, changes);
    }

    fn removed_media(&self, operations: &[IndexOperation], each_media: &mut dyn FnMut(&Object)) {
        for operation in operations {
            if let IndexOperation::Remove(index) = operation {
                let message = self.get(*index);
                message.iter().flat_map(|message| self.message_media(message)).for_each(|media| each_media(&media));
            }
        }
    }

    pub fn delete(&self, ids: &[MessageId], each_media: &mut dyn FnMut(&Object), changes: &mut MessageChanges) {
        self.deleted.borrow_mut().add_messages(ids, uptime());
        for (peer, ids) in by_peer(ids.iter().copied(), |id| id.peer) {
            self.uncount_unstored(peer, &ids, &mut changes.counters);
            let mut operations = Vec::new();
            ids.into_iter().for_each(|id| self.index.remove(id, &mut operations));
            self.removed_media(&operations, each_media);
            self.apply(peer, operations, changes);
        }
    }

    pub fn delete_range(
        &self,
        peer: PeerId,
        namespace: i32,
        range: &IdRange,
        each_media: &mut dyn FnMut(&Object),
        changes: &mut MessageChanges,
    ) {
        if range.is_empty() {
            return;
        }
        self.deleted.borrow_mut().add_range(peer, namespace, range.clone(), uptime());
        if namespace == self.seed.counter_namespace {
            for key in self.counters.keys(peer) {
                self.counters.remove_range(&key, range, &mut changes.counters);
            }
        }
        let mut operations = Vec::new();
        for index in self.index.in_range(peer, namespace, range, false, 0) {
            self.index.remove(index.id, &mut operations);
        }
        self.removed_media(&operations, each_media);
        self.apply(peer, operations, changes);
    }

    pub fn delete_from_author(
        &self,
        (peer, namespace): (PeerId, i32),
        author: PeerId,
        each_media: &mut dyn FnMut(&Object),
        changes: &mut MessageChanges,
    ) {
        let ids = self.by_author(peer, namespace, |found, _| found == Some(author));
        self.delete(&ids, each_media, changes);
    }

    pub fn delete_forwarded_from(
        &self,
        (peer, namespace): (PeerId, i32),
        author: PeerId,
        each_media: &mut dyn FnMut(&Object),
        changes: &mut MessageChanges,
    ) {
        let ids = self.by_author(peer, namespace, |_, found| found == Some(author));
        self.delete(&ids, each_media, changes);
    }

    pub fn delete_with_global_tags(&self, each_media: &mut dyn FnMut(&Object), changes: &mut MessageChanges) {
        let messages = self.global_tags.all().into_iter().filter_map(|entry| match entry {
            GlobalTagEntry::Message(index) => Some(index.id),
            GlobalTagEntry::Hole(_) => None,
        });
        self.delete(&messages.collect::<Vec<_>>(), each_media, changes);
    }

    pub fn set_grouping_key(&self, ids: &[MessageId], key: i64, changes: &mut MessageChanges) {
        let mut indices: Vec<_> = ids.iter().filter_map(|id| self.index.get(*id)).collect();
        indices.sort();
        for index in indices {
            let Some(mut message) = self.get(index).filter(|message| message.group_stable_id.is_some()) else {
                continue;
            };
            message.grouping_key = Some(key);
            self.store(&message);
            let removed = RemovedMessage { index, tags: message.tags, thread: message.thread };
            changes.add_operation(index.id.peer, MessageOperation::Remove(vec![removed]));
            changes.add_operation(index.id.peer, MessageOperation::Insert(message.into()));
        }
    }

    pub fn move_unsent(
        &self,
        after: MessageId,
        except: &BTreeSet<MessageId>,
        timestamp: i32,
        changes: &mut MessageChanges,
    ) {
        let mut ids = self.unsent.all();
        ids.retain(|id| (id.peer, id.namespace) == (after.peer, after.namespace) && id.id > after.id);
        ids.retain(|id| !except.contains(id));
        ids.sort();
        ids.into_iter().rev().for_each(|id| self.set_timestamp(id, timestamp, changes));
    }
}

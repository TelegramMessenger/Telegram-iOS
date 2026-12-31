use std::collections::BTreeMap;

use crate::history::{HistoryTables, MessageChanges, MessageOperation};
use crate::holes::HolePlace;
use crate::ids::{IdRange, MessageId, MessageIndex, PeerId};
use crate::message::{flags, message_record, StoredMessage};
use crate::message_lists::{read_index, Start};
use crate::read_states::{IncomingCount, PeerReadStates, ReadOutcome, ReadPosition, ReadState, ReadSync, TopMessage};

impl HistoryTables {
    fn range_messages(&self, first: MessageIndex, last: MessageIndex) -> Vec<StoredMessage> {
        let (start, end) = (self.key(first).predecessor(), self.key(last).successor());
        let mut messages = Vec::new();
        self.value_box.range(self.spec, &start, &end, 0, |key, value| {
            messages.extend(message_record::decode(read_index(first.id.peer, key), value));
            true
        });
        messages
    }

    pub(crate) fn incoming_among(&self, indices: &[MessageIndex]) -> IncomingCount {
        let mut result = IncomingCount::default();
        for index in indices {
            let MessageId { peer, namespace, id } = index.id;
            match self.stored(*index) {
                Some(message) => result.count += i32::from(flags::is_incoming(message.flags)),
                None => result.has_holes |= !self.holes.containing(peer, namespace, None, id).is_empty(),
            }
        }
        result
    }

    fn has_near_holes(&self, peer: PeerId, namespace: i32, range: &IdRange) -> bool {
        !self.holes.closest(&HolePlace::everywhere(peer, namespace, None), range).is_empty()
    }

    fn incoming_in_ids(&self, peer: PeerId, namespace: i32, range: &IdRange) -> IncomingCount {
        if range.is_empty() {
            return IncomingCount::default();
        }
        IncomingCount {
            count: self.index.incoming_in_range(peer, namespace, range),
            has_holes: self.has_near_holes(peer, namespace, range),
        }
    }

    fn incoming_between(&self, first: MessageIndex, last: MessageIndex) -> (IncomingCount, Vec<MessageId>) {
        if first > last {
            return (IncomingCount::default(), Vec::new());
        }
        let mut messages = self.range_messages(first, last);
        messages.retain(|message| flags::is_incoming(message.flags));
        let range = first.id.id..=last.id.id;
        let has_holes = !range.is_empty() && self.has_near_holes(first.id.peer, first.id.namespace, &range);
        let count = IncomingCount { count: messages.len() as i32, has_holes };
        (count, messages.iter().map(|message| message.index.id).collect())
    }

    fn outgoing_between(&self, first: MessageIndex, last: MessageIndex) -> Vec<MessageId> {
        let messages = self.range_messages(first, last).into_iter();
        messages.filter(|message| !flags::is_incoming(message.flags)).map(|message| message.index.id).collect()
    }

    fn note_states(&self, peer: PeerId, states: Option<PeerReadStates>, changes: &mut MessageChanges) {
        if let Some(states) = states {
            changes.add_operation(peer, MessageOperation::UpdateReadState(states));
        }
    }

    fn note_outcome(&self, peer: PeerId, outcome: ReadOutcome, changes: &mut MessageChanges) -> Vec<MessageId> {
        self.note_states(peer, outcome.states, changes);
        if outcome.needs_validation {
            self.read_sync.set(peer, Some(ReadSync::Validate), &mut changes.read_sync);
        }
        outcome.read_messages
    }

    pub fn reset_read_states(&self, states: &BTreeMap<PeerId, PeerReadStates>, changes: &mut MessageChanges) {
        for (peer, namespaces) in states {
            self.note_states(*peer, self.read_states.reset(*peer, namespaces), changes);
            self.read_sync.set(*peer, None, &mut changes.read_sync);
        }
    }

    fn top_message(&self, peer: PeerId, namespace: i32) -> Option<TopMessage> {
        let index = self.index.top(peer, namespace)?;
        let ends_history = self.get(index).is_some_and(|message| !flags::is_incoming(message.flags));
        Some(TopMessage { id: index.id.id, ends_history })
    }

    fn read_id(&self, id: MessageId, top: Option<TopMessage>, is_interactive: bool) -> ReadOutcome {
        self.read_states.read_incoming_id(id, top, is_interactive, |first, last| {
            self.incoming_in_ids(id.peer, id.namespace, &(first..=last))
        })
    }

    fn read_index(&self, index: MessageIndex, counted_namespace: i32) -> ReadOutcome {
        let top = self.index.top(index.id.peer, index.id.namespace);
        let counted =
            |index: MessageIndex| MessageIndex { id: MessageId { namespace: counted_namespace, ..index.id }, ..index };
        self.read_states
            .read_incoming_index(index, top, |first, last| self.incoming_between(counted(first), counted(last)))
    }

    pub fn read_incoming(&self, id: MessageId, changes: &mut MessageChanges) {
        let outcome = self.read_id(id, self.top_message(id.peer, id.namespace), false);
        self.note_outcome(id.peer, outcome, changes);
    }

    pub fn read_outgoing(&self, id: MessageId, changes: &mut MessageChanges) {
        self.note_outcome(id.peer, self.read_states.read_outgoing_id(id), changes);
    }

    pub fn read_outgoing_index(&self, index: MessageIndex, changes: &mut MessageChanges) -> Vec<MessageId> {
        let outcome = self.read_states.read_outgoing_index(index, |first, last| self.outgoing_between(first, last));
        self.note_outcome(index.id.peer, outcome, changes)
    }

    fn read_up_to(&self, index: MessageIndex) -> Option<ReadOutcome> {
        let MessageId { peer, namespace, .. } = index.id;
        let states = self.read_states.get(peer)?;
        let is_id_based = |state: &ReadState| matches!(state.position, ReadPosition::Ids { .. });
        if let Some(state) = states.get(&namespace) {
            return Some(match is_id_based(state) {
                true => self.read_id(index.id, self.top_message(peer, namespace), true),
                false => self.read_index(index, namespace),
            });
        }
        states.iter().find_map(|(other, state)| {
            let top = self.index.top(peer, *other).filter(|top| *top <= index)?;
            Some(if is_id_based(state) { self.read_id(top.id, None, false) } else { self.read_index(top, namespace) })
        })
    }

    pub fn read_interactively(&self, index: MessageIndex, changes: &mut MessageChanges) -> Vec<MessageId> {
        let states = self.read_states.get(index.id.peer).unwrap_or_default();
        let mut read = self.read_namespace(index, changes);
        for (namespace, _) in states.iter().filter(|(_, state)| state.count != 0) {
            if *namespace == index.id.namespace {
                continue;
            }
            let id = MessageId { namespace: *namespace, id: 1, ..index.id };
            let list = self.lists.history(id.peer, *namespace);
            let start = Start::at(MessageIndex { id, ..index });
            if let Some(latest) = list.earlier(start, None, 1).first() {
                read.extend(self.read_namespace(*latest, changes));
            }
        }
        read
    }

    pub(crate) fn read_namespace(&self, index: MessageIndex, changes: &mut MessageChanges) -> Vec<MessageId> {
        let peer = index.id.peer;
        let outcome =
            self.read_up_to(index).unwrap_or_else(|| ReadOutcome { needs_validation: true, ..ReadOutcome::default() });
        let is_pushed = outcome.states.is_some() || outcome.needs_validation;
        self.note_states(peer, outcome.states, changes);
        if is_pushed {
            let sync = ReadSync::Push { states: self.read_states.get(peer), then_validate: outcome.needs_validation };
            self.read_sync.set(peer, Some(sync), &mut changes.read_sync);
        }
        outcome.read_messages
    }

    pub fn mark_unread(
        &self,
        peer: PeerId,
        namespace: i32,
        is_marked_unread: bool,
        is_interactive: bool,
        changes: &mut MessageChanges,
    ) {
        let Some(states) = self.read_states.mark_unread(peer, namespace, is_marked_unread) else { return };
        if is_interactive {
            let sync = ReadSync::Push { states: Some(states.clone()), then_validate: false };
            self.read_sync.set(peer, Some(sync), &mut changes.read_sync);
        }
        self.note_states(peer, Some(states), changes);
    }
}

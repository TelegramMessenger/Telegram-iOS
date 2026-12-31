use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use crate::buffer::{Reader, Writer};
use crate::host::Host;
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::key::{Key, KeyBytes};
use crate::postbox::{Changes, Tables};
use crate::seed::Seed;
use crate::value_box::{TableSpec, ValueBox};
use crate::view::assign;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReadPosition {
    Ids { incoming: i32, outgoing: i32, known: i32 },
    Indices { incoming: MessageIndex, outgoing: MessageIndex },
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct ReadState {
    pub position: ReadPosition,
    pub count: i32,
    pub is_marked_unread: bool,
}

impl ReadState {
    pub const fn ids(incoming: i32, outgoing: i32, known: i32, count: i32, is_marked_unread: bool) -> Self {
        Self { position: ReadPosition::Ids { incoming, outgoing, known }, count, is_marked_unread }
    }

    pub const fn indices(incoming: MessageIndex, outgoing: MessageIndex, count: i32, is_marked_unread: bool) -> Self {
        Self { position: ReadPosition::Indices { incoming, outgoing }, count, is_marked_unread }
    }

    pub fn is_unread(&self) -> bool {
        self.count > 0 || self.is_marked_unread
    }

    pub fn is_incoming_read(&self, index: MessageIndex) -> bool {
        match self.position {
            ReadPosition::Ids { incoming, .. } => incoming >= index.id.id,
            ReadPosition::Indices { incoming, .. } => incoming >= index,
        }
    }

    pub fn is_outgoing_read(&self, index: MessageIndex) -> bool {
        match self.position {
            ReadPosition::Ids { outgoing, .. } => outgoing >= index.id.id,
            ReadPosition::Indices { outgoing, .. } => outgoing >= index,
        }
    }

    fn counts_as_new(&self, index: MessageIndex) -> bool {
        match self.position {
            ReadPosition::Ids { incoming, known, .. } => index.id.id > known && index.id.id > incoming,
            ReadPosition::Indices { incoming, .. } => index > incoming,
        }
    }
}

pub type PeerReadStates = BTreeMap<i32, ReadState>;

pub fn unread_count(states: &PeerReadStates) -> i32 {
    states.values().fold(0, |total, state| total.wrapping_add(state.count))
}

pub fn is_unread(states: &PeerReadStates) -> bool {
    states.values().any(ReadState::is_unread)
}

pub fn is_marked_unread(states: &PeerReadStates) -> bool {
    states.values().any(|state| state.is_marked_unread)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
pub struct IncomingCount {
    pub count: i32,
    pub has_holes: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct ReadOutcome {
    pub states: Option<PeerReadStates>,
    pub needs_validation: bool,
    pub read_messages: Vec<MessageId>,
}

impl ReadOutcome {
    fn unknown() -> Self {
        Self { needs_validation: true, ..Self::default() }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct TopMessage {
    pub id: i32,
    pub ends_history: bool,
}

pub struct ReadStateTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
    seed: Rc<Seed>,
    initial: RefCell<BTreeMap<PeerId, PeerReadStates>>,
}

fn write_index(output: &mut Writer, index: MessageIndex) {
    output.i32(index.timestamp).i64(index.id.peer.to_i64()).i32(index.id.namespace).i32(index.id.id);
}

fn read_index(input: &mut Reader) -> Option<MessageIndex> {
    let timestamp = input.i32()?;
    let id = MessageId { peer: PeerId::from_i64(input.i64()?), namespace: input.i32()?, id: input.i32()? };
    Some(MessageIndex { id, timestamp })
}

fn encode(states: &PeerReadStates) -> Vec<u8> {
    let mut output = Writer::default();
    output.count(states.len());
    for (namespace, state) in states {
        output.i32(*namespace);
        match state.position {
            ReadPosition::Ids { incoming, outgoing, known } => {
                output.i8(0).i32(incoming).i32(outgoing).i32(known);
            }
            ReadPosition::Indices { incoming, outgoing } => {
                output.i8(1);
                write_index(&mut output, incoming);
                write_index(&mut output, outgoing);
            }
        }
        output.i32(state.count).i32(i32::from(state.is_marked_unread));
    }
    output.take()
}

fn decode(value: &[u8]) -> Option<PeerReadStates> {
    let input = &mut Reader::new(value);
    let mut states = PeerReadStates::new();
    for _ in 0..input.i32()? {
        let namespace = input.i32()?;
        let position = if input.i8()? == 0 {
            ReadPosition::Ids { incoming: input.i32()?, outgoing: input.i32()?, known: input.i32()? }
        } else {
            ReadPosition::Indices { incoming: read_index(input)?, outgoing: read_index(input)? }
        };
        let (count, flags) = (input.i32()?, input.i32()?);
        states.insert(namespace, ReadState { position, count, is_marked_unread: flags & 1 != 0 });
    }
    Some(states)
}

fn by_namespace(indices: impl IntoIterator<Item = MessageIndex>) -> BTreeMap<i32, Vec<MessageIndex>> {
    let mut result: BTreeMap<i32, Vec<MessageIndex>> = BTreeMap::new();
    for index in indices {
        result.entry(index.id.namespace).or_default().push(index);
    }
    result
}

impl ReadStateTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32, seed: Rc<Seed>) -> Self {
        Self { value_box, spec: TableSpec::int64(id), seed, initial: RefCell::default() }
    }

    pub fn get(&self, peer: PeerId) -> Option<PeerReadStates> {
        self.value_box.get(self.spec, &Key::from_i64(peer.to_i64())).as_deref().and_then(decode)
    }

    fn store(&self, peer: PeerId, previous: PeerReadStates, states: &PeerReadStates) {
        self.initial.borrow_mut().entry(peer).or_insert(previous);
        self.value_box.set(self.spec, &Key::from_i64(peer.to_i64()), &encode(states));
    }

    fn change(&self, peer: PeerId, states: PeerReadStates, namespace: i32, state: ReadState) -> Option<PeerReadStates> {
        let mut updated = states.clone();
        updated.insert(namespace, state);
        self.store(peer, states, &updated);
        Some(updated)
    }

    pub fn reset(&self, peer: PeerId, namespaces: &PeerReadStates) -> Option<PeerReadStates> {
        let Some(states) = self.get(peer) else {
            self.store(peer, PeerReadStates::new(), namespaces);
            return Some(namespaces.clone());
        };
        let mut updated = states.clone();
        updated.extend(namespaces.iter().map(|(namespace, state)| (*namespace, *state)));
        if updated == states {
            return None;
        }
        self.store(peer, states, &updated);
        Some(updated)
    }

    pub fn add_incoming(&self, peer: PeerId, indices: &BTreeSet<MessageIndex>) -> ReadOutcome {
        let Some(states) = self.get(peer) else { return ReadOutcome::unknown() };
        let mut updated = states.clone();
        let mut is_updated = false;
        for (namespace, indices) in by_namespace(indices.iter().copied()) {
            let Some(state) = states.get(&namespace).or_else(|| self.seed.default_read_states.get(&namespace)) else {
                continue;
            };
            let added = indices.iter().filter(|index| state.counts_as_new(**index)).count();
            if added != 0 {
                let count = state.count.saturating_add(i32::try_from(added).unwrap_or(i32::MAX));
                updated.insert(namespace, ReadState { count, ..*state });
                is_updated = true;
            }
        }
        if !is_updated {
            return ReadOutcome::default();
        }
        self.store(peer, states, &updated);
        ReadOutcome { states: Some(updated), ..ReadOutcome::default() }
    }

    pub fn delete(
        &self,
        peer: PeerId,
        indices: &[MessageIndex],
        incoming: impl Fn(&[MessageIndex]) -> IncomingCount,
    ) -> ReadOutcome {
        let Some(states) = self.get(peer) else { return ReadOutcome::unknown() };
        let mut updated = states.clone();
        let mut outcome = ReadOutcome::default();
        let mut is_updated = false;
        for (namespace, indices) in by_namespace(indices.iter().copied()) {
            let Some(state) = updated.get_mut(&namespace) else {
                outcome.needs_validation = true;
                continue;
            };
            let unread: Vec<_> = indices.into_iter().filter(|index| !state.is_incoming_read(*index)).collect();
            let known = incoming(&unread);
            let count = state.count - known.count;
            outcome.needs_validation |= known.has_holes || count < 0;
            state.count = count.max(0);
            is_updated = true;
        }
        if is_updated {
            self.store(peer, states, &updated);
            outcome.states = Some(updated);
        }
        outcome
    }

    pub fn read_incoming_id(
        &self,
        id: MessageId,
        top: Option<TopMessage>,
        is_interactive: bool,
        incoming: impl Fn(i32, i32) -> IncomingCount,
    ) -> ReadOutcome {
        let Some(states) = self.get(id.peer) else { return ReadOutcome::unknown() };
        let Some(state) = states.get(&id.namespace).copied() else { return ReadOutcome::unknown() };
        let ReadPosition::Ids { incoming: max_read, outgoing, known } = state.position else {
            return ReadOutcome::default();
        };
        let reads_everything = top.is_some_and(|top| {
            let is_past = is_interactive && id.id > top.id && id.id >= known && id.id >= max_read;
            id.id == top.id || top.ends_history || is_past
        });
        let is_past_mark = max_read < id.id;
        if !is_past_mark && !(reads_everything && state.count != 0) && !state.is_marked_unread {
            return ReadOutcome::default();
        }
        let mut read = if is_past_mark { incoming(max_read + 1, id.id) } else { IncomingCount::default() };
        if reads_everything && read.count != state.count {
            read = IncomingCount { count: state.count, has_holes: true };
        }
        let position = ReadPosition::Ids { incoming: max_read.max(id.id), outgoing, known };
        let state = ReadState { position, count: (state.count - read.count).max(0), is_marked_unread: false };
        ReadOutcome {
            states: self.change(id.peer, states, id.namespace, state),
            needs_validation: read.has_holes,
            read_messages: Vec::new(),
        }
    }

    pub fn read_incoming_index(
        &self,
        index: MessageIndex,
        top: Option<MessageIndex>,
        incoming: impl Fn(MessageIndex, MessageIndex) -> (IncomingCount, Vec<MessageId>),
    ) -> ReadOutcome {
        let peer = index.id.peer;
        let Some(states) = self.get(peer) else { return ReadOutcome::unknown() };
        let Some(state) = states.get(&index.id.namespace).copied() else { return ReadOutcome::unknown() };
        let ReadPosition::Indices { incoming: max_read, outgoing } = state.position else {
            return ReadOutcome::default();
        };
        let is_past_top = top.is_some_and(|top| index >= top) && state.count != 0;
        if max_read >= index && !state.is_marked_unread && !is_past_top {
            return ReadOutcome::default();
        }
        let (read, read_messages) = incoming(max_read.successor_in_peer(), index);
        let count = if is_past_top { read.count.max(state.count) } else { read.count };
        let position = ReadPosition::Indices { incoming: index, outgoing };
        let state = ReadState { position, count: (state.count - count).max(0), is_marked_unread: false };
        ReadOutcome {
            states: self.change(peer, states, index.id.namespace, state),
            needs_validation: read.has_holes,
            read_messages,
        }
    }

    pub fn read_outgoing_id(&self, id: MessageId) -> ReadOutcome {
        let Some(states) = self.get(id.peer) else { return ReadOutcome::unknown() };
        let Some(state) = states.get(&id.namespace).copied() else { return ReadOutcome::unknown() };
        match state.position {
            ReadPosition::Ids { incoming, outgoing, known } if outgoing < id.id => {
                let position = ReadPosition::Ids { incoming, outgoing: id.id, known };
                let states = self.change(id.peer, states, id.namespace, ReadState { position, ..state });
                ReadOutcome { states, ..ReadOutcome::default() }
            }
            _ => ReadOutcome::default(),
        }
    }

    pub fn read_outgoing_index(
        &self,
        index: MessageIndex,
        outgoing_messages: impl Fn(MessageIndex, MessageIndex) -> Vec<MessageId>,
    ) -> ReadOutcome {
        let (peer, namespace) = (index.id.peer, index.id.namespace);
        let Some(states) = self.get(peer) else { return ReadOutcome::unknown() };
        let Some(state) = states.get(&namespace).copied() else { return ReadOutcome::unknown() };
        match state.position {
            ReadPosition::Indices { incoming, outgoing } if outgoing < index => {
                let read_messages = outgoing_messages(outgoing.successor_in_peer(), index);
                let position = ReadPosition::Indices { incoming, outgoing: index };
                let states = self.change(peer, states, namespace, ReadState { position, ..state });
                ReadOutcome { states, needs_validation: false, read_messages }
            }
            _ => ReadOutcome::default(),
        }
    }

    pub fn mark_unread(&self, peer: PeerId, namespace: i32, is_marked_unread: bool) -> Option<PeerReadStates> {
        let states = self.get(peer)?;
        let state = *states.get(&namespace)?;
        if state.is_marked_unread == is_marked_unread {
            return None;
        }
        self.change(peer, states, namespace, ReadState { is_marked_unread, ..state })
    }

    pub fn altered(&self) -> BTreeMap<PeerId, PeerReadStates> {
        self.initial.borrow().clone()
    }

    pub fn is_altered(&self, peer: PeerId) -> bool {
        self.initial.borrow().contains_key(&peer)
    }

    pub fn before_commit(&self) {
        self.initial.borrow_mut().clear();
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum ReadSync {
    Push { states: Option<PeerReadStates>, then_validate: bool },
    Validate,
}

pub type ReadSyncChanges = BTreeMap<PeerId, Option<ReadSync>>;

pub struct ReadSyncTable {
    value_box: Rc<ValueBox>,
    spec: TableSpec,
}

fn decode_sync(value: &[u8], states: impl FnOnce() -> Option<PeerReadStates>) -> ReadSync {
    match value {
        [0, then_validate, ..] => ReadSync::Push { states: states(), then_validate: *then_validate != 0 },
        _ => ReadSync::Validate,
    }
}

impl ReadSyncTable {
    pub fn new(value_box: Rc<ValueBox>, id: i32) -> Self {
        Self { value_box, spec: TableSpec::compact_int64(id) }
    }

    pub fn set(&self, peer: PeerId, sync: Option<ReadSync>, changes: &mut ReadSyncChanges) {
        let key = Key::from_i64(peer.to_i64());
        match &sync {
            Some(ReadSync::Push { then_validate, .. }) => {
                self.value_box.set(self.spec, &key, &[0, u8::from(*then_validate)]);
            }
            Some(ReadSync::Validate) => self.value_box.set(self.spec, &key, &[1]),
            None => self.value_box.remove(self.spec, &key, false),
        }
        changes.insert(peer, sync);
    }

    pub fn get(&self, peer: PeerId, states: &ReadStateTable) -> Option<ReadSync> {
        let value = self.value_box.get(self.spec, &Key::from_i64(peer.to_i64()))?;
        Some(decode_sync(&value, || states.get(peer)))
    }

    pub fn all(&self, states: &ReadStateTable) -> BTreeMap<PeerId, ReadSync> {
        let mut rows = Vec::new();
        self.value_box.scan(self.spec, |key, value| {
            rows.push((PeerId::from_i64(key.i64_at(0)), value.to_vec()));
            true
        });
        rows.into_iter().map(|(peer, value)| (peer, decode_sync(&value, || states.get(peer)))).collect()
    }
}

pub struct ReadSyncView {
    operations: BTreeMap<PeerId, ReadSync>,
}

impl ReadSyncView {
    pub fn new(sync: &ReadSyncTable, states: &ReadStateTable) -> Self {
        Self { operations: sync.all(states) }
    }

    pub fn refresh(&mut self, sync: &ReadSyncTable, states: &ReadStateTable) -> bool {
        assign(&mut self.operations, sync.all(states))
    }

    pub fn operations(&self) -> &BTreeMap<PeerId, ReadSync> {
        &self.operations
    }

    pub fn replay(&mut self, changes: &ReadSyncChanges) -> bool {
        changes.iter().fold(false, |updated, (peer, operation)| {
            let previous = match operation {
                Some(operation) => self.operations.insert(*peer, operation.clone()),
                None => self.operations.remove(peer),
            };
            updated | (previous != *operation)
        })
    }
}

impl Tables {
    fn asks_host(&self, peer: PeerId, question: impl FnOnce(&dyn Host, &[u8], Option<&[u8]>) -> bool) -> bool {
        let Some(object) = self.peers.peers.get(peer) else { return false };
        let host = self.peers.host();
        let associated = host.peer(&object).associated.and_then(|peer| self.peers.peers.get(peer));
        question(host.as_ref(), &object, associated.as_deref())
    }

    pub fn counts_threads(&self, peer: PeerId) -> bool {
        self.asks_host(peer, |host, object, associated| host.counts_threads(object, associated))
    }

    pub(crate) fn threads_are_peers(&self, peer: PeerId) -> bool {
        self.asks_host(peer, |host, object, associated| host.threads_are_peers(object, associated))
    }

    pub fn unread_states(&self, peer: PeerId, handles_threads: bool) -> Option<PeerReadStates> {
        if !handles_threads || !self.counts_threads(peer) {
            return self.history.read_states.get(peer);
        }
        let position = ReadPosition::Ids { incoming: 1, outgoing: 1, known: 1 };
        let count = self.threads.summary(peer).map_or(0, |summary| summary.unread);
        Some(PeerReadStates::from([(0, ReadState { position, count, is_marked_unread: false })]))
    }

    pub(crate) fn may_have_unread_change(&self, peer: PeerId, handles_threads: bool, changes: &Changes) -> bool {
        let updated = &changes.peers.peers;
        let associated = || self.peers.peer(peer).and_then(|peer| peer.associated);
        self.history.read_states.is_altered(peer)
            || handles_threads
                && (changes.threads.previous_summaries.contains_key(&peer)
                    || updated.contains_key(&peer)
                    || associated().is_some_and(|peer| updated.contains_key(&peer)))
    }
}

pub struct UnreadStateView {
    peer: PeerId,
    handles_threads: bool,
    states: Option<PeerReadStates>,
}

impl UnreadStateView {
    pub fn new(tables: &Tables, peer: PeerId, handles_threads: bool) -> Self {
        Self { peer, handles_threads, states: tables.unread_states(peer, handles_threads) }
    }

    pub fn states(&self) -> Option<&PeerReadStates> {
        self.states.as_ref()
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        tables.may_have_unread_change(self.peer, self.handles_threads, changes)
            && assign(&mut self.states, tables.unread_states(self.peer, self.handles_threads))
    }
}

use std::collections::{BTreeMap, BTreeSet};
use std::ops::RangeInclusive;
use std::rc::Rc;

use crate::history::MessageOperation;
use crate::history_entries::{count_to_anchor, Anchor, RenderedEntry, ViewHole};
use crate::history_input::{HistoryHoles, HistoryInput, HistoryLocation, Namespaces};
use crate::history_state::{LoadedHistory, LoadingHistory, LoadingStep, Sample, Sampling};
use crate::holes::{HoleChanges, HoleOperation, HoleSpace};
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::message::{flags, StoredMessage};
use crate::message_lists::EntryLocation;
use crate::newest_indexed::NewestIndexed;
use crate::postbox::{Changes, Tables};
use crate::read_states::{unread_count, PeerReadStates, ReadPosition, ReadState};
use crate::rendered_message::Message;
use crate::stories::StoryStats;
use crate::typing_drafts::DraftPlace;
use crate::view::{assign, CombinedPart, CombinedView, View, ViewKey};
use crate::wanted_holes::{WantedHistory, WantedHoles};

const GROUP_LIMIT: usize = 20;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HistoryAnchor {
    Earliest,
    Latest,
    Message(MessageId),
    Index(MessageIndex),
    Unread,
}

pub type ReadStates = BTreeMap<PeerId, PeerReadStates>;

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HistoryRequest {
    pub location: HistoryLocation,
    pub anchor: HistoryAnchor,
    pub count: usize,
    pub space: HoleSpace,
    pub namespaces: Namespaces,
    pub completes_groups: bool,
    pub has_positions: bool,
    pub clips_holes: bool,
    pub ignored_timestamps: Option<RangeInclusive<i32>>,
    pub ignored_ids: BTreeSet<MessageId>,
    pub kept_ids: BTreeSet<MessageId>,
    pub shows_anchor_while_loading: bool,
    pub read_states: Option<ReadStates>,
    pub wants_holes_filled: bool,
    pub companions: Vec<ViewKey>,
    pub newest_indexed: BTreeSet<i32>,
    pub follows_fill: bool,
}

impl HistoryRequest {
    pub fn new(location: HistoryLocation, anchor: HistoryAnchor, count: usize) -> Self {
        Self {
            location,
            anchor,
            count,
            space: HoleSpace::Everywhere,
            namespaces: Namespaces::All,
            completes_groups: false,
            has_positions: false,
            clips_holes: true,
            ignored_timestamps: None,
            ignored_ids: BTreeSet::new(),
            kept_ids: BTreeSet::new(),
            shows_anchor_while_loading: false,
            read_states: None,
            wants_holes_filled: true,
            companions: Vec::new(),
            newest_indexed: BTreeSet::new(),
            follows_fill: false,
        }
    }

    fn input(&self) -> HistoryInput {
        HistoryInput {
            location: self.location.clone(),
            space: self.space.clone(),
            namespaces: self.namespaces.clone(),
            completes_groups: self.completes_groups,
            has_positions: self.has_positions,
            ignored_timestamps: self.ignored_timestamps.clone(),
            ignored_ids: self.ignored_ids.clone(),
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum HistoryUpdate {
    Initial,
    Generic,
    HoleFilled,
    LocationChanged,
}

enum State {
    Loading(LoadingHistory),
    Loaded(Box<LoadedHistory>),
}

enum Sampled {
    Hole(ViewHole),
    Entries(Sample),
}

pub struct HistoryView {
    request: Box<HistoryRequest>,
    renders: bool,
    fixed_read_states: Option<ReadStates>,
    read_states: Option<ReadStates>,
    state: State,
    sampled: Sampled,
    story_stats: BTreeMap<PeerId, StoryStats>,
    thread_reads: Option<BTreeMap<i64, i32>>,
    typing: Option<Rc<Message>>,
    is_in_chat_list: bool,
    companions: CombinedView,
    newest_indexed: NewestIndexed,
    last_update: HistoryUpdate,
}

impl Tables {
    pub fn chat_location(&self, peer: PeerId, thread: Option<i64>) -> HistoryLocation {
        let earlier = || {
            let data = self.peers.cached_data.get(peer)?;
            self.history.host.cached_peer_data(&data).associated_history.filter(|id| id.peer != peer)
        };
        match thread.is_none().then(earlier).flatten() {
            Some(earlier) => HistoryLocation::Joined { peer, earlier: Some(earlier) },
            None => HistoryLocation::Chat { peer, thread },
        }
    }

    fn current_read_states(&self, location: &HistoryLocation) -> Option<ReadStates> {
        match location {
            HistoryLocation::Chat { peer, thread: None } | HistoryLocation::Joined { peer, .. } => {
                Some(BTreeMap::from([(*peer, self.history.read_states.get(*peer)?)]))
            }
            HistoryLocation::Chat { peer, thread: Some(thread) } => {
                let read = self.threads.info(*peer, *thread)?.max_outgoing_read;
                let states = PeerReadStates::from([(0, ReadState::ids(0, read, 0, 0, false))]);
                Some(BTreeMap::from([(*peer, states)]))
            }
            _ => None,
        }
    }

    fn is_in_chat_list(&self, location: &HistoryLocation) -> bool {
        location.main_peer().is_some_and(|peer| self.chat_list.listed(peer).is_some())
    }

    fn unread_anchor(&self, peer: PeerId) -> Option<HistoryAnchor> {
        let (namespace, state) = self.history.read_states.get(peer)?.into_iter().next()?;
        (state.count != 0).then(|| state.anchor(peer, namespace))
    }

    pub fn interest_anchor(&self, location: &HistoryLocation, custom_unread: Option<MessageId>) -> HistoryAnchor {
        let scroll = |peer| Some(HistoryAnchor::Index(self.interface_states.get(peer, None)?.scroll_index?));
        let is_in_chat_list = self.is_in_chat_list(location);
        let anchor = match location {
            HistoryLocation::Chat { peer, thread } => match custom_unread {
                Some(id) => Some(HistoryAnchor::Message(id)),
                None if thread.is_none() && is_in_chat_list => self.unread_anchor(*peer).or_else(|| scroll(*peer)),
                None => None,
            },
            HistoryLocation::Joined { peer, .. } => {
                let peers = location.peers().into_iter().rev().filter(|_| is_in_chat_list);
                peers.flat_map(|peer| self.unread_anchor(peer)).next().or_else(|| scroll(*peer))
            }
            HistoryLocation::Comments { read, .. } | HistoryLocation::Listed { read, .. } => {
                read.map(HistoryAnchor::Message)
            }
        };
        anchor.unwrap_or(HistoryAnchor::Latest)
    }
}

impl ReadState {
    pub(crate) fn anchor(&self, peer: PeerId, namespace: i32) -> HistoryAnchor {
        match self.position {
            ReadPosition::Ids { incoming, .. } => HistoryAnchor::Message(MessageId { peer, namespace, id: incoming }),
            ReadPosition::Indices { incoming, .. } => HistoryAnchor::Index(incoming),
        }
    }
}

fn unread_anchor(tables: &Tables, location: &HistoryLocation) -> HistoryAnchor {
    let peer = location.main_peer().filter(|_| location.is_stored() && location.thread().is_none());
    peer.and_then(|peer| tables.unread_anchor(peer)).unwrap_or(HistoryAnchor::Latest)
}

fn load(tables: &Tables, request: &HistoryRequest) -> State {
    let input = request.input();
    let anchor = match request.anchor {
        HistoryAnchor::Unread => unread_anchor(tables, &request.location),
        anchor => anchor,
    };
    let anchor = match anchor {
        HistoryAnchor::Earliest => Anchor::Earliest,
        HistoryAnchor::Index(index) => Anchor::Index(index),
        HistoryAnchor::Message(id) => {
            let shows_anchor = request.shows_anchor_while_loading;
            let mut loading = LoadingHistory::new(tables, &input, id, request.location.thread(), shows_anchor);
            return match loading.step(tables) {
                LoadingStep::Ready(anchor, holes) => loaded(tables, request, anchor, holes),
                LoadingStep::Hole(_) => State::Loading(loading),
            };
        }
        HistoryAnchor::Latest | HistoryAnchor::Unread => Anchor::Latest,
    };
    let holes = input.holes(tables);
    loaded(tables, request, anchor, holes)
}

fn loaded(tables: &Tables, request: &HistoryRequest, anchor: Anchor, holes: HistoryHoles) -> State {
    State::Loaded(Box::new(LoadedHistory::new(tables, request.input(), anchor, request.count + 1, holes)))
}

fn load_newest_indexed(tables: &Tables, request: &HistoryRequest) -> NewestIndexed {
    let location = &request.location;
    match location.main_peer().filter(|_| location.is_stored() && request.space == HoleSpace::Everywhere) {
        Some(peer) => tables.newest_indexed(peer, location.thread(), request.newest_indexed.iter().copied()),
        None => NewestIndexed::new(),
    }
}

impl HistoryView {
    pub fn new(tables: &Tables, request: HistoryRequest) -> Self {
        Self::with_rendering(tables, request, true)
    }

    pub(crate) fn unrendered(tables: &Tables, request: HistoryRequest) -> Self {
        Self::with_rendering(tables, request, false)
    }

    fn with_rendering(tables: &Tables, request: HistoryRequest, renders: bool) -> Self {
        let read_states = tables.current_read_states(&request.location);
        let mut state = load(tables, &request);
        let mut view = Self {
            fixed_read_states: request.read_states.clone().or_else(|| read_states.clone()),
            read_states,
            sampled: sample(tables, &request, renders, &mut state),
            state,
            story_stats: BTreeMap::new(),
            thread_reads: None,
            typing: None,
            is_in_chat_list: tables.is_in_chat_list(&request.location),
            companions: CombinedView::new(tables, &request.companions),
            newest_indexed: load_newest_indexed(tables, &request),
            last_update: if request.follows_fill { HistoryUpdate::HoleFilled } else { HistoryUpdate::Initial },
            request: Box::new(request),
            renders,
        };
        view.update_story_stats(tables);
        view.update_thread_reads(tables);
        view.load_typing(tables);
        view
    }

    pub fn location(&self) -> &HistoryLocation {
        &self.request.location
    }

    pub fn space(&self) -> &HoleSpace {
        &self.request.space
    }

    pub fn story_stats(&self) -> &BTreeMap<PeerId, StoryStats> {
        &self.story_stats
    }

    pub fn fixed_read_states(&self) -> Option<&ReadStates> {
        self.fixed_read_states.as_ref()
    }

    pub fn read_states(&self) -> Option<&ReadStates> {
        self.read_states.as_ref()
    }

    pub fn is_in_chat_list(&self) -> bool {
        self.is_in_chat_list
    }

    pub fn companions(&self) -> &[CombinedPart] {
        self.companions.parts()
    }

    pub fn newest_indexed(&self) -> impl Iterator<Item = &Message> {
        self.newest_indexed.values().flatten()
    }

    pub fn last_update(&self) -> HistoryUpdate {
        self.last_update
    }

    pub fn hole(&self) -> Option<ViewHole> {
        match &self.sampled {
            Sampled::Hole(hole) => Some(*hole),
            Sampled::Entries(sample) => sample.hole,
        }
    }

    pub(crate) fn sample(&self) -> Option<&Sample> {
        match &self.sampled {
            Sampled::Hole(_) => None,
            Sampled::Entries(sample) => Some(sample),
        }
    }

    pub fn reset(&mut self, tables: &Tables) {
        self.state = load(tables, &self.request);
        self.sampled = sample(tables, &self.request, self.renders, &mut self.state);
        self.update_story_stats(tables);
        self.update_thread_reads(tables);
        self.load_typing(tables);
    }

    fn typing_place(&self) -> Option<DraftPlace> {
        match self.request.location {
            HistoryLocation::Chat { peer, thread } if self.request.space == HoleSpace::Everywhere => {
                Some((peer, thread))
            }
            _ => None,
        }
    }

    fn load_typing(&mut self, tables: &Tables) {
        let place = self.typing_place().filter(|place| {
            let shown = tables.typing_drafts.get(*place);
            shown.is_some_and(|shown| self.request.namespaces.contains(shown.draft.namespace))
        });
        self.typing = place.and_then(|place| tables.typing_message(place)).map(Rc::new);
    }

    fn sampled_entries(&self) -> &[RenderedEntry] {
        self.sample().map_or(&[], |sample| &sample.entries)
    }

    fn update_thread_reads(&mut self, tables: &Tables) -> bool {
        let HistoryLocation::Chat { peer, thread: None } = self.request.location else { return false };
        if !tables.counts_threads(peer) || !tables.threads_are_peers(peer) {
            return false;
        }
        let threads: BTreeSet<_> =
            self.sampled_entries().iter().filter_map(|entry| entry.message.stored.thread).collect();
        let reads = threads
            .into_iter()
            .filter_map(|thread| Some((thread, tables.threads.info(peer, thread)?.max_outgoing_read)));
        let reads = reads.collect();
        assign(&mut self.thread_reads, Some(reads))
    }

    fn update_story_stats(&mut self, tables: &Tables) -> bool {
        let authors = self.sampled_entries().iter().filter(|entry| entry.message.author.is_some());
        let authors: BTreeSet<_> = authors.filter_map(|entry| entry.message.stored.author).collect();
        let stats = authors.into_iter().filter_map(|author| Some((author, tables.stories.stats(author)?))).collect();
        assign(&mut self.story_stats, stats)
    }

    fn follow_location(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let earlier_of = |peer: &PeerId| {
            let (_, data) = changes.peers.cached_data.get(peer)?;
            Some(tables.history.host.cached_peer_data(data).associated_history)
        };
        let earlier = match &self.request.location {
            HistoryLocation::Chat { peer, thread: None } => earlier_of(peer).flatten().map(|id| (*peer, Some(id))),
            HistoryLocation::Joined { peer, earlier } => {
                earlier_of(peer).filter(|updated| updated != earlier).map(|updated| (*peer, updated))
            }
            _ => None,
        };
        let Some((peer, earlier)) = earlier else { return false };
        self.request.location = HistoryLocation::Joined { peer, earlier };
        true
    }

    fn watched_holes<'a>(&self, holes: &'a HoleChanges) -> Vec<(PeerId, i32, &'a HoleOperation)> {
        let location = &self.request.location;
        let (peers, thread) = (location.peers(), location.thread());
        let is_followed = match location {
            HistoryLocation::Listed { .. } => false,
            HistoryLocation::Comments { .. } => {
                self.request.space == HoleSpace::Everywhere && matches!(self.state, State::Loaded(_))
            }
            _ => true,
        };
        let holes = holes.iter().filter(|(place, _)| {
            is_followed && place.space == self.request.space && place.thread == thread && peers.contains(&place.peer)
        });
        let operations =
            holes.flat_map(|(place, operations)| operations.iter().map(move |operation| (place, operation)));
        operations.map(|(place, operation)| (place.peer, place.namespace, operation)).collect()
    }

    fn replay_changes(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let holes = self.watched_holes(&changes.messages.holes);
        let mut has_changes = !holes.is_empty() && self.request.location.is_stored();
        match &mut self.state {
            State::Loading(loading) => {
                for (peer, namespace, operation) in holes {
                    has_changes |= match operation {
                        HoleOperation::Insert(range) => loading.has_hole((peer, namespace), range),
                        HoleOperation::Remove(range) => loading.remove_hole((peer, namespace), range),
                    };
                }
                has_changes |= loading.shows_anchor()
                    && (changes.messages.operations.contains_key(&loading.id.peer)
                        || !changes.messages.media.is_empty()
                        || !changes.peers.peers.is_empty());
            }
            State::Loaded(history) => {
                for peer in self.request.location.peers() {
                    for operation in changes.messages.operations.get(&peer).into_iter().flatten() {
                        has_changes |= replay_operation(tables, &self.request, history, operation);
                        if let (MessageOperation::UpdateReadState(states), Some(current)) =
                            (operation, &mut self.read_states)
                        {
                            if self.request.location.thread().is_none() {
                                current.insert(peer, states.clone());
                            }
                        }
                    }
                }
                for (peer, namespace, operation) in holes {
                    has_changes |= match operation {
                        HoleOperation::Insert(range) => history.insert_hole((peer, namespace), range),
                        HoleOperation::Remove(range) => history.remove_hole((peer, namespace), range),
                    };
                }
                if let HistoryLocation::Chat { peer, thread: Some(thread) } = self.request.location {
                    let is_updated = changes.threads.infos.contains(&(peer, thread));
                    if let Some(states) = tables.current_read_states(&self.request.location).filter(|_| is_updated) {
                        self.read_states = Some(states);
                        has_changes = true;
                    }
                }
                has_changes |= history.update_media(tables, &changes.messages.media);
                has_changes |= history.update_stories(tables, &changes.stories.stories);
                has_changes |= history.update_peers(&changes.peers.peers);
            }
        }
        has_changes
    }

    pub fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let mut has_changes = self.replay_changes(tables, changes);
        if has_changes {
            let step = match &mut self.state {
                State::Loading(loading) => Some(loading.step(tables)),
                State::Loaded(_) => None,
            };
            if let Some(LoadingStep::Ready(anchor, holes)) = step {
                self.state = loaded(tables, &self.request, anchor, holes);
            }
            self.sampled = sample(tables, &self.request, self.renders, &mut self.state);
        }
        for peer in self.request.location.peers() {
            let operations = changes.messages.operations.get(&peer).map_or(&[][..], Vec::as_slice);
            has_changes |= tables.replay_newest_indexed(&mut self.newest_indexed, operations);
        }
        if has_changes || !changes.stories.peer_states.is_empty() {
            has_changes |= self.update_story_stats(tables);
        }
        if has_changes || !changes.threads.infos.is_empty() {
            has_changes |= self.update_thread_reads(tables);
        }
        if self.typing_place().is_some_and(|place| changes.typing_drafts.contains(&place)) {
            self.load_typing(tables);
            has_changes = true;
        }
        if !changes.chats.operations.is_empty() {
            self.is_in_chat_list = tables.is_in_chat_list(&self.request.location);
        }
        self.companions.replay(tables, changes) | has_changes
    }

    pub fn snapshot(&self) -> HistorySnapshot {
        let mut snapshot = match &self.sampled {
            Sampled::Hole(_) => self.loading_snapshot(),
            Sampled::Entries(sample) => self.loaded_snapshot(sample),
        };
        if !snapshot.is_anchor_only {
            snapshot.last_read = last_read(&self.request.location, self.fixed_read_states.as_ref(), &snapshot.entries);
        }
        if let Some(message) = self.typing.clone().filter(|_| !snapshot.has_hole_above) {
            let entry = RenderedEntry { message, location: None, is_author_contact: false };
            snapshot.entries.push(SnapshotEntry { entry, is_read: false });
            snapshot.entries.sort_by_key(SnapshotEntry::index);
        }
        snapshot
    }

    fn loading_snapshot(&self) -> HistorySnapshot {
        let State::Loading(loading) = &self.state else { return HistorySnapshot::loading() };
        let entries = loading.entries.iter().map(|entry| SnapshotEntry { entry: entry.clone(), is_read: false });
        let entries: Vec<_> =
            entries.filter(|entry| self.request.namespaces.contains(entry.index().id.namespace)).collect();
        let anchor = loading.anchor.filter(|_| !entries.is_empty()).map_or(Anchor::Latest, Anchor::Index);
        HistorySnapshot { is_anchor_only: !entries.is_empty(), anchor, entries, ..HistorySnapshot::loading() }
    }

    fn is_read(&self, entry: &RenderedEntry) -> bool {
        if let Some(reads) = &self.thread_reads {
            let read = entry.message.stored.thread.and_then(|thread| reads.get(&thread));
            return read.is_some_and(|read| entry.message.id().id <= *read);
        }
        let states = self.read_states.as_ref().and_then(|states| states.get(&entry.message.id().peer));
        states.is_some_and(|states| {
            entry.message.stored.flags & flags::INCOMING == 0
                && states
                    .get(&entry.message.id().namespace)
                    .is_some_and(|state| state.is_outgoing_read(entry.message.stored.index))
        })
    }

    fn loaded_snapshot(&self, sample: &Sample) -> HistorySnapshot {
        let shown =
            sample.entries.iter().filter(|entry| self.request.namespaces.contains(entry.message.id().namespace));
        let mut entries: Vec<_> =
            shown.map(|entry| SnapshotEntry { entry: entry.clone(), is_read: self.is_read(entry) }).collect();
        let lower = count_to_anchor(&entries, sample.anchor, SnapshotEntry::index);
        let has_later = entries.len() - lower > self.request.count;
        let later = if has_later { entries.pop().map(|entry| entry.index()) } else { None };
        let has_earlier = lower > self.request.count;
        let earlier = has_earlier.then(|| entries.remove(0).index());
        let has_hole = sample.hole.is_some();
        let is_clipped = sample.has_hole_below || sample.has_hole_above;
        HistorySnapshot {
            anchor: sample.anchor,
            earlier,
            later,
            has_hole_below: sample.has_hole_below,
            has_hole_above: sample.has_hole_above,
            is_loading: (sample.entries.is_empty() && has_hole) || (entries.is_empty() && is_clipped),
            is_loading_earlier: sample.entries.len() <= 1 && has_hole,
            is_anchor_only: false,
            last_read: None,
            entries,
        }
    }
}

fn sample(tables: &Tables, request: &HistoryRequest, renders: bool, state: &mut State) -> Sampled {
    match state {
        State::Loading(loading) => match loading.step(tables) {
            LoadingStep::Hole(hole) => Sampled::Hole(hole),
            LoadingStep::Ready(anchor, holes) => {
                *state = loaded(tables, request, anchor, holes);
                sample(tables, request, renders, state)
            }
        },
        State::Loaded(history) => {
            let sampling = Sampling { clips_holes: request.clips_holes, kept_ids: &request.kept_ids, renders };
            Sampled::Entries(history.sample(tables, &sampling))
        }
    }
}

fn joins_space(tables: &Tables, request: &HistoryRequest, message: &StoredMessage) -> bool {
    let input = request.input();
    let completes_groups = request.completes_groups || matches!(request.space, HoleSpace::Custom(..));
    if input.matches(message) {
        return true;
    }
    let group = (completes_groups && message.group_stable_id.is_some())
        .then(|| tables.history.group(message.index.id, GROUP_LIMIT))
        .flatten();
    group.is_some_and(|group| group.iter().any(|message| input.matches(message)))
}

fn replay_operation(
    tables: &Tables,
    request: &HistoryRequest,
    history: &mut LoadedHistory,
    operation: &MessageOperation,
) -> bool {
    match operation {
        MessageOperation::Insert(message) => {
            let thread = request.location.thread();
            let is_in_thread = (request.location.is_stored() && thread.is_none()) || message.thread == thread;
            let is_shown = is_in_thread
                && request.namespaces.contains(message.index.id.namespace)
                && joins_space(tables, request, message);
            if is_shown {
                history.add_message(message.clone())
            } else {
                history.note_message(message.index.id)
            }
        }
        MessageOperation::Remove(removed) => {
            let removed = removed.iter().filter(|message| request.namespaces.contains(message.index.id.namespace));
            removed.fold(false, |is_updated, message| history.remove(message.index) | is_updated)
        }
        MessageOperation::UpdateEmbeddedMedia(index, media) => {
            request.namespaces.contains(index.id.namespace) && history.set_embedded_media(*index, media)
        }
        MessageOperation::UpdateGroups(groups) => history.set_groups(groups),
        MessageOperation::UpdateReadState(_) => {
            !matches!(request.location, HistoryLocation::Chat { thread: Some(_), .. })
        }
        MessageOperation::UpdateTimestamp(index, timestamp) => history.set_timestamp(*index, *timestamp),
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct SnapshotEntry {
    pub entry: RenderedEntry,
    pub is_read: bool,
}

impl SnapshotEntry {
    pub fn index(&self) -> MessageIndex {
        self.entry.message.stored.index
    }

    pub fn location(&self) -> Option<EntryLocation> {
        self.entry.location
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct HistorySnapshot {
    pub anchor: Anchor,
    pub entries: Vec<SnapshotEntry>,
    pub earlier: Option<MessageIndex>,
    pub later: Option<MessageIndex>,
    pub has_hole_below: bool,
    pub has_hole_above: bool,
    pub is_loading: bool,
    pub is_loading_earlier: bool,
    pub is_anchor_only: bool,
    pub last_read: Option<MessageIndex>,
}

impl HistorySnapshot {
    fn loading() -> Self {
        Self {
            anchor: Anchor::Latest,
            entries: Vec::new(),
            earlier: None,
            later: None,
            has_hole_below: true,
            has_hole_above: true,
            is_loading: true,
            is_loading_earlier: true,
            is_anchor_only: false,
            last_read: None,
        }
    }

    pub fn last_read_with(&self, states: &ReadStates) -> Option<MessageIndex> {
        if self.is_anchor_only {
            None
        } else {
            last_read_in_chats(states, &self.entries)
        }
    }

    pub fn anchor_only(&self) -> Option<Self> {
        let Anchor::Index(anchor) = self.anchor else { return None };
        let message = &self.entries.iter().find(|entry| entry.index().id == anchor.id)?.entry.message;
        let group = message.stored.grouping_key;
        let is_shown = |entry: &&SnapshotEntry| {
            let message = &entry.entry.message;
            let is_sibling =
                group.is_some() && message.stored.grouping_key == group && message.id().peer == anchor.id.peer;
            message.id() == anchor.id || is_sibling
        };
        let entries = self.entries.iter().filter(is_shown).map(|entry| SnapshotEntry {
            entry: RenderedEntry { location: None, ..entry.entry.clone() },
            is_read: false,
        });
        let entries = entries.collect();
        Some(Self { anchor: self.anchor, entries, is_anchor_only: true, ..Self::loading() })
    }
}

fn last_read_in(
    entries: &[SnapshotEntry],
    peer: PeerId,
    namespace: i32,
    is_read: impl Fn(MessageIndex) -> bool,
) -> Option<MessageIndex> {
    let is_here = |index: MessageIndex| index.id.peer == peer && index.id.namespace == namespace;
    let is_read_here = |entry: &SnapshotEntry| is_here(entry.index()) && is_read(entry.index());
    let (position, read) = match entries.iter().rposition(is_read_here) {
        Some(position) => (position, entries[position].index()),
        None => {
            let first = entries.iter().position(|entry| is_here(entry.index()))?;
            (first, entries[first].index().predecessor_in_peer())
        }
    };
    let outgoing =
        entries[position + 1..].iter().take_while(|entry| !flags::is_incoming(entry.entry.message.stored.flags));
    Some(outgoing.last().map_or(read, SnapshotEntry::index))
}

fn last_read_in_chats(states: &ReadStates, entries: &[SnapshotEntry]) -> Option<MessageIndex> {
    if !states.values().any(|states| unread_count(states) > 0) {
        return None;
    }
    let states = states.iter().flat_map(|(peer, states)| states.iter().map(move |state| (*peer, state)));
    let read = states.filter_map(|(peer, (namespace, state)): (PeerId, (&i32, &ReadState))| {
        last_read_in(entries, peer, *namespace, |index| state.is_incoming_read(index))
    });
    read.max()
}

fn last_read(
    location: &HistoryLocation,
    states: Option<&ReadStates>,
    entries: &[SnapshotEntry],
) -> Option<MessageIndex> {
    match location {
        HistoryLocation::Comments { read, .. } | HistoryLocation::Listed { read, .. } => {
            let read = (*read)?;
            last_read_in(entries, read.peer, read.namespace, |index| index.id <= read)
        }
        _ => last_read_in_chats(states?, entries),
    }
}

impl View for HistoryView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_updated = self.replay(tables, changes);
        let location = &self.request.location;
        let peers = location.peers();
        let has_new_holes = changes.messages.holes.keys().any(|place| {
            let is_followed = match location {
                HistoryLocation::Chat { thread, .. } => place.thread == *thread,
                _ => location.is_stored(),
            };
            is_followed && peers.contains(&place.peer)
        });
        self.last_update = if has_new_holes { HistoryUpdate::HoleFilled } else { HistoryUpdate::Generic };
        let is_moved = self.follow_location(tables, changes);
        if is_moved {
            self.last_update = HistoryUpdate::LocationChanged;
            self.reset(tables);
        }
        is_updated || is_moved
    }

    fn refresh(&mut self, tables: &Tables) -> bool {
        self.last_update = HistoryUpdate::Generic;
        self.reset(tables);
        true
    }

    fn add_wanted_holes(&self, holes: &mut WantedHoles) {
        let hole = self.hole().filter(|_| self.request.wants_holes_filled);
        holes.history.extend(hole.map(|hole| WantedHistory { hole, space: self.request.space.clone() }));
    }
}

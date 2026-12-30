use std::cell::RefCell;
use std::collections::{BTreeMap, BTreeSet};
use std::time::{Duration, Instant};

use crate::host::Object;
use crate::ids::{MessageId, MessageIndex, PeerId};
use crate::message::{flags, StoredMessage};
use crate::postbox::{Changes, Tables, Transaction};
use crate::rendered_message::Message;
use crate::view::{assign, View};

const DRAFT_LIFETIME: Duration = Duration::from_secs(20);
const FINISHED_LIFETIME: Duration = Duration::from_secs(300);
const FIRST_VERSION: u32 = 100_000;
const FIRST_DRAFT_ID: i32 = i32::MAX - 50_000;
const DRAFT_IDS: u64 = 65_536;
const DRAFT_NAMESPACE: i32 = 1;

pub type DraftPlace = (PeerId, Option<i64>);

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct TypingDraft {
    pub id: i64,
    pub namespace: i32,
    pub thread: Option<i64>,
    pub author: PeerId,
    pub timestamp: i32,
    pub text: String,
    pub attributes: Vec<Object>,
    pub is_stopped: bool,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ShownDraft {
    pub draft: TypingDraft,
    pub stable_id: u32,
    pub stable_version: u32,
}

#[derive(Default)]
pub struct TypingDrafts {
    shown: RefCell<BTreeMap<DraftPlace, (ShownDraft, Instant)>>,
    finished: RefCell<BTreeMap<(DraftPlace, i64), (i32, Instant)>>,
}

pub fn draft_message_id(peer: PeerId, id: i64) -> MessageId {
    let id = id as u64;
    let offset = ((id ^ (id >> 32)) % DRAFT_IDS) as i32;
    MessageId { peer, namespace: DRAFT_NAMESPACE, id: FIRST_DRAFT_ID - offset }
}

impl TypingDrafts {
    pub fn get(&self, place: DraftPlace) -> Option<ShownDraft> {
        self.shown.borrow().get(&place).map(|(draft, _)| draft.clone())
    }

    pub fn typed_places(&self) -> BTreeSet<DraftPlace> {
        let shown = self.shown.borrow();
        shown.iter().filter(|(_, (shown, _))| !shown.draft.is_stopped).map(|(place, _)| *place).collect()
    }

    pub fn is_finished(&self, place: DraftPlace, id: i64, timestamp: i32) -> bool {
        self.finished
            .borrow()
            .get(&(place, id))
            .is_some_and(|(ended, time)| timestamp <= *ended && time.elapsed() < FINISHED_LIFETIME)
    }

    fn finish(&self, place: DraftPlace, id: i64, timestamp: i32) {
        let mut finished = self.finished.borrow_mut();
        finished.retain(|_, (_, time)| time.elapsed() < FINISHED_LIFETIME);
        let ended = finished.get(&(place, id)).map_or(timestamp, |(ended, _)| timestamp.max(*ended));
        finished.insert((place, id), (ended, Instant::now()));
    }

    fn expiration(shown: &(ShownDraft, Instant)) -> Option<Instant> {
        (!shown.0.draft.is_stopped).then(|| shown.1 + DRAFT_LIFETIME)
    }

    pub fn next_expiration(&self) -> Option<Instant> {
        self.shown.borrow().values().filter_map(Self::expiration).min()
    }

    fn expired(&self) -> Vec<DraftPlace> {
        let (shown, now) = (self.shown.borrow(), Instant::now());
        let is_expired = |shown| Self::expiration(shown).is_some_and(|time| time <= now);
        shown.iter().filter(|(_, shown)| is_expired(shown)).map(|(place, _)| *place).collect()
    }
}

impl Transaction<'_> {
    pub fn update_typing_draft(
        &mut self,
        place: DraftPlace,
        update: impl FnOnce(Option<&TypingDraft>) -> Option<TypingDraft>,
    ) {
        let drafts = &self.tables.typing_drafts;
        let current = drafts.get(place);
        let Some(draft) = update(current.as_ref().map(|current| &current.draft)) else {
            if drafts.shown.borrow_mut().remove(&place).is_some() {
                self.changes.typing_drafts.insert(place);
            }
            return;
        };
        let known = current.filter(|current| current.draft.id == draft.id);
        let (stable_id, stable_version) = known.map_or_else(
            || (self.tables.history.metadata.next_stable_id(), FIRST_VERSION),
            |known| (known.stable_id, known.stable_version.wrapping_add(FIRST_VERSION + 1)),
        );
        drafts.shown.borrow_mut().insert(place, (ShownDraft { draft, stable_id, stable_version }, Instant::now()));
        self.changes.typing_drafts.insert(place);
    }

    pub fn finish_typing_draft(&mut self, place: DraftPlace, id: i64, timestamp: i32) {
        self.tables.typing_drafts.finish(place, id, timestamp);
    }

    pub fn expire_typing_drafts(&mut self) {
        for place in self.tables.typing_drafts.expired() {
            self.update_typing_draft(place, |_| None);
        }
    }
}

impl Tables {
    pub fn typing_message(&self, place: DraftPlace) -> Option<Message> {
        let ShownDraft { draft, stable_id, stable_version } = self.typing_drafts.get(place)?;
        let peer = self.peers.peers.get(place.0)?;
        let author = self.peers.peers.get(draft.author)?;
        let stored = StoredMessage {
            index: MessageIndex { id: draft_message_id(place.0, draft.id), timestamp: draft.timestamp },
            stable_id,
            stable_version,
            thread: draft.thread,
            flags: flags::INCOMING,
            author: Some(draft.author),
            text: draft.text,
            attributes: draft.attributes,
            ..StoredMessage::default()
        };
        Some(Message {
            thread_info: self.thread_info_of(&stored),
            stored,
            media: Vec::new(),
            peers: BTreeMap::from([(place.0, peer), (draft.author, author.clone())]),
            author: Some(author),
            forward_author: None,
            forward_source: None,
            associated_ids: Vec::new(),
            associated_messages: BTreeMap::new(),
            associated_media: BTreeMap::new(),
            associated_stories: BTreeMap::new(),
        })
    }
}

pub struct TypingDraftView {
    place: DraftPlace,
    message: Option<Box<Message>>,
}

impl TypingDraftView {
    pub fn new(tables: &Tables, place: DraftPlace) -> Self {
        Self { place, message: tables.typing_message(place).map(Box::new) }
    }

    pub fn message(&self) -> Option<&Message> {
        self.message.as_deref()
    }
}

impl View for TypingDraftView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        let is_affected = changes.typing_drafts.contains(&self.place);
        if is_affected {
            self.message = tables.typing_message(self.place).map(Box::new);
        }
        is_affected
    }
}

pub struct TypedPlacesView {
    places: BTreeSet<DraftPlace>,
}

impl TypedPlacesView {
    pub fn new(tables: &Tables) -> Self {
        Self { places: tables.typing_drafts.typed_places() }
    }

    pub fn places(&self) -> &BTreeSet<DraftPlace> {
        &self.places
    }
}

impl View for TypedPlacesView {
    fn replay(&mut self, tables: &Tables, changes: &Changes) -> bool {
        !changes.typing_drafts.is_empty() && assign(&mut self.places, tables.typing_drafts.typed_places())
    }
}

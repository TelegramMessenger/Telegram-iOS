use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryView};
use postbox_core::holes::{HolePlace, ALL_IDS};
use postbox_core::ids::{IdRange, MessageId, MessageIndex, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::read_states::{
    unread_count, IncomingCount, PeerReadStates, ReadOutcome, ReadPosition, ReadState, ReadSync, ReadSyncView,
    TopMessage,
};
use postbox_core::seed::Seed;
use serde_json::{json, Value};

use crate::history_checks::{message, put_peer, user};
use crate::{sample, unsupported, Probe};

const PEER: i64 = 200;
const CHANNEL: i64 = 910;

fn seed() -> Seed {
    Seed { chat_namespaces: [0].into(), holes: [(0, [(0, [].into())].into())].into(), ..Seed::default() }
}

fn state([incoming, outgoing, known]: [i32; 3], count: i32, is_marked_unread: bool) -> ReadState {
    ReadState { position: ReadPosition::Ids { incoming, outgoing, known }, count, is_marked_unread }
}

fn fields(states: Option<&PeerReadStates>) -> Value {
    let Some(state) = states.and_then(|states| states.get(&0)) else { return Value::Null };
    match state.position {
        ReadPosition::Ids { incoming, outgoing, known } => {
            json!(["idBased", incoming, outgoing, known, state.count, state.is_marked_unread])
        }
        ReadPosition::Indices { incoming, outgoing } => json!([
            "indexBased",
            incoming.id.id,
            incoming.timestamp,
            outgoing.id.id,
            outgoing.timestamp,
            state.count,
            state.is_marked_unread
        ]),
    }
}

fn count(states: Option<&PeerReadStates>) -> Value {
    json!(states.map(unread_count))
}

fn sync_name(sync: Option<&ReadSync>) -> Value {
    json!(sync.map(|sync| match sync {
        ReadSync::Validate => "validate",
        ReadSync::Push { .. } => "push",
    }))
}

struct ReadStates(Postbox);

impl ReadStates {
    fn reset(&mut self, state: ReadState) -> Result<(), Error> {
        self.0.transaction(|tx| drop(tx.tables().history.read_states.reset(user(PEER), &[(0, state)].into())))
    }

    fn read(&mut self, id: i32, incoming: i32, top: (i32, bool), is_interactive: bool) -> Result<ReadOutcome, Error> {
        let id = MessageId { peer: user(PEER), namespace: 0, id };
        let top = TopMessage { id: top.0, ends_history: top.1 };
        let incoming = IncomingCount { count: incoming, has_holes: false };
        self.0.transaction(|tx| {
            tx.tables().history.read_states.read_incoming_id(id, Some(top), is_interactive, |_, _| incoming)
        })
    }

    fn delete_five(&mut self) -> Result<Vec<Value>, Error> {
        let index = |id| MessageIndex { id: MessageId { peer: user(PEER), namespace: 0, id }, timestamp: 1000 + id };
        let indices: Vec<_> = (1..=5).map(index).collect();
        let incoming = |unread: &[MessageIndex]| IncomingCount { count: unread.len() as i32, has_holes: false };
        let outcome =
            self.0.transaction(|tx| tx.tables().history.read_states.delete(user(PEER), &indices, incoming))?;
        Ok(vec![json!(outcome.needs_validation), count(outcome.states.as_ref()), self.stored()?])
    }

    fn stored(&mut self) -> Result<Value, Error> {
        self.0.clear_memory_caches();
        self.0.transaction(|tx| count(tx.tables().history.read_states.get(user(PEER)).as_ref()))
    }

    fn sync(&mut self) -> Result<Value, Error> {
        self.0.transaction(|tx| sync_name(tx.read_sync(user(PEER)).as_ref()))
    }
}

fn read_marks(states: &mut ReadStates, name: &str) -> Result<Vec<Value>, Error> {
    match name {
        "delete-more-unread" | "delete-fewer-unread" => {
            states.reset(state([0, 0, 10], if name == "delete-more-unread" { 2 } else { 7 }, false))?;
            states.delete_five()
        }
        "interactive-past-stored-at-server-top" => {
            states.reset(state([10, 0, 12], 2, false))?;
            let ReadOutcome { states: read, needs_validation, .. } = states.read(12, 1, (11, false), true)?;
            Ok(vec![count(read.as_ref()), fields(read.as_ref()), json!(needs_validation), states.stored()?])
        }
        "interactive-past-stored-short-of-server" => {
            states.reset(state([10, 0, 12], 3, false))?;
            Ok(vec![count(states.read(11, 1, (9, false), true)?.states.as_ref())])
        }
        "interactive-below-mark" => {
            states.reset(state([14, 0, 12], 1, false))?;
            let outcome = states.read(13, 0, (11, false), true)?;
            Ok(vec![json!(outcome.states.is_none()), states.stored()?])
        }
        "server-read-past-stored-top" => {
            states.reset(state([10, 0, 12], 2, false))?;
            let outcome = states.read(12, 1, (11, false), false)?;
            Ok(vec![count(outcome.states.as_ref()), json!(outcome.needs_validation)])
        }
        "remove-more-unread-schedules-validation" => {
            let ids = 1..=5;
            let messages: Vec<_> =
                ids.clone().map(|id| message(user(PEER), id, 1000 + id, &format!("m{id}"))).collect();
            states.reset(state([0, 0, 10], 0, false))?;
            states.0.transaction(|tx| tx.add_messages(messages))?;
            let added = states.sync()?;
            states.reset(state([0, 0, 10], 2, false))?;
            let ids: Vec<_> = ids.map(|id| MessageId { peer: user(PEER), namespace: 0, id }).collect();
            states.0.transaction(|tx| tx.delete_messages(&ids, |_| {}))?;
            Ok(vec![added, states.stored()?, states.sync()?])
        }
        "older-incoming-never-lowers-mark" => {
            states.reset(state([25, 0, 30], 1, false))?;
            let read = fields(states.read(23, 0, (30, true), false)?.states.as_ref());
            Ok(vec![read[1].clone(), read[4].clone()])
        }
        "read-over-maximal-mark" => {
            states.reset(state([i32::MAX, 0, 30], 2, true))?;
            let outcome = states.read(30, 0, (30, false), true)?;
            Ok(vec![fields(outcome.states.as_ref()), json!(outcome.needs_validation), states.stored()?])
        }
        name => unsupported(&format!("rst-{name}")),
    }
}

fn posts(ids: IdRange) -> Vec<StoreMessage> {
    ids.map(|id| message(user(CHANNEL), id, 1000 + id, &format!("post {id}"))).collect()
}

fn channel(postbox: &mut Postbox, name: &str) -> Result<Vec<Value>, Error> {
    let channel: PeerId = user(CHANNEL);
    let reset = |tx: &mut Transaction, state| tx.reset_read_states(&[(channel, [(0, state)].into())].into());
    let states = |tx: &mut Transaction| tx.tables().history.read_states.get(channel);
    let is_member_later = name.contains("legacy-reset");
    let first = if is_member_later { [1, 1, 1] } else { [0, 1, i32::MAX - 1] };
    postbox.transaction(|tx| {
        put_peer(tx, channel, "channel", false);
        reset(tx, state(first, 0, false));
    })?;
    let last = if name == "interactive-read-schedules-push" { 4 } else { 6 };
    postbox.transaction(|tx| tx.add_messages(posts(2..=last)))?;
    match name {
        "posts-non-member-not-counted" | "posts-legacy-reset-counted" => {
            postbox.transaction(|tx| tx.add_newest_messages(posts(7..=9)))?;
            Ok(vec![postbox.transaction(|tx| count(states(tx).as_ref()))?])
        }
        "history-view-non-member" | "history-view-legacy-reset" => {
            let place = HolePlace::everywhere(channel, 0, None);
            postbox.transaction(|tx| tx.close_history_range(&place, &ALL_IDS))?;
            let snapshot = postbox.read(|tables| {
                let location = tables.chat_location(channel, None);
                HistoryView::new(tables, HistoryRequest::new(location, HistoryAnchor::Latest, 10)).snapshot()
            })?;
            Ok(vec![json!(snapshot.entries.len()), json!(snapshot.last_read.is_some() == is_member_later)])
        }
        "interactive-read-schedules-push" => {
            let (_, samples) = sample(
                postbox,
                |tables| ReadSyncView::new(&tables.history.read_sync, &tables.history.read_states),
                move |view: &ReadSyncView| sync_name(view.operations().get(&channel)),
            )?;
            let index = MessageIndex { id: MessageId { peer: channel, namespace: 0, id: 4 }, timestamp: 1004 };
            postbox.transaction(|tx| tx.read_interactively(index))?;
            let samples = samples.take();
            Ok(vec![json!(samples[0].is_null()), samples[1].clone()])
        }
        "server-reset-replaces" => {
            let server = state([0, 0, 6], 5, false);
            postbox.transaction(|tx| reset(tx, server))?;
            let after = postbox.transaction(|tx| fields(states(tx).as_ref()))?;
            postbox.transaction(|tx| tx.add_newest_messages(posts(7..=7)))?;
            let unread = postbox.transaction(|tx| count(states(tx).as_ref()))?;
            Ok(vec![after, fields(Some(&[(0, server)].into())), unread])
        }
        name => unsupported(&format!("nmc-{name}")),
    }
}

impl Probe {
    pub fn read_checks(&mut self, name: &str) -> Result<Vec<Value>, Error> {
        let mut postbox = self.own(seed())?;
        match name.split_once('-') {
            Some(("rst", name)) => read_marks(&mut ReadStates(postbox), name),
            Some(("nmc", name)) => channel(&mut postbox, name),
            _ => unsupported(name),
        }
    }
}

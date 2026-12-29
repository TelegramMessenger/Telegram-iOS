use std::collections::BTreeSet;

use postbox_core::counters::{CounterKey, CounterStatsView};
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{
    is_marked_unread, is_unread, unread_count, PeerReadStates, ReadPosition, ReadState, ReadSync, ReadSyncView,
    UnreadStateView,
};
use postbox_core::tag_summaries::TagSummaryKey;
use postbox_core::tag_views::TagSummaryView;
use serde_json::{json, Value};

use crate::convert::{ids, ranges, stats_fields};
use crate::unread::{fields, flag};
use crate::{bytes, hex, int, list, long, text, unsupported, Probe, Watch};

fn snapshot(states: Option<&PeerReadStates>) -> Value {
    states.map_or(Value::Null, |states| {
        let rows: Vec<_> = states.iter().map(|(namespace, state)| fields(*namespace, state)).collect();
        json!([unread_count(states), is_marked_unread(states), is_unread(states), rows])
    })
}

fn sync_snapshot(sync: Option<&ReadSync>) -> Value {
    match sync {
        None => Value::Null,
        Some(ReadSync::Validate) => json!(["validate"]),
        Some(ReadSync::Push { states, then_validate }) => json!(["push", then_validate, snapshot(states.as_ref())]),
    }
}

fn change(tx: &mut Transaction, op: &[Value], peer: PeerId, namespace: i32) -> Vec<Value> {
    let id = |value: &Value| MessageId { peer, namespace, id: int(value) };
    let index = |place: usize| MessageIndex { id: id(&op[place]), timestamp: int(&op[place + 1]) };
    let mut reset = |position, count: &Value, mark: &Value| {
        let state = ReadState { position, count: int(count), is_marked_unread: flag(mark) };
        tx.reset_read_states(&[(peer, [(namespace, state)].into())].into());
    };
    match text(&op[1]) {
        "ids" => {
            let position = ReadPosition::Ids { incoming: int(&op[4]), outgoing: int(&op[5]), known: int(&op[6]) };
            reset(position, &op[7], &op[8]);
        }
        "indices" => {
            reset(ReadPosition::Indices { incoming: index(4), outgoing: index(6) }, &op[8], &op[9]);
        }
        "boundary" => {
            let states = tx.tables().history.read_states.get(peer).expect("read states");
            let state = states.get(&namespace);
            let is_read =
                |is_read: fn(&ReadState, MessageIndex) -> bool| state.is_some_and(|state| is_read(state, index(4)));
            return vec![json!(is_read(ReadState::is_incoming_read)), json!(is_read(ReadState::is_outgoing_read))];
        }
        "incoming" => tx.read_incoming(id(&op[4])),
        "outgoing" => tx.read_outgoing(id(&op[4])),
        "mark" => tx.mark_unread(peer, namespace, flag(&op[4]), flag(&op[5])),
        "validate" => tx.set_read_sync(peer, Some(ReadSync::Validate)),
        "push" => {
            let states = tx.tables().history.read_states.get(peer);
            tx.set_read_sync(peer, Some(ReadSync::Push { states, then_validate: flag(&op[4]) }));
        }
        "ack" => tx.set_read_sync(peer, None),
        "add" => {
            let message = |value: &Value| {
                let mut message = StoreMessage::new(id(value), 1000 + int(value));
                message.data.flags = flags::INCOMING;
                message.data.text = "Unread".to_owned();
                message
            };
            tx.add_newest_messages(list(&op[4]).iter().map(message).collect());
        }
        "delete" => tx.delete_messages(&list(&op[4]).iter().map(id).collect::<Vec<_>>(), |_| {}),
        "read" => {
            let states = &tx.tables().history.read_states;
            let view = UnreadStateView::new(states, peer);
            let count = view.states().map_or(0, unread_count);
            return vec![snapshot(states.get(peer).as_ref()), snapshot(view.states()), json!(count)];
        }
        "sync" => {
            let history = &tx.tables().history;
            let view = ReadSyncView::new(&history.read_sync, &history.read_states);
            return vec![sync_snapshot(tx.read_sync(peer).as_ref()), sync_snapshot(view.operations().get(&peer))];
        }
        name => unsupported(&format!("counters {name}")),
    }
    Vec::new()
}

fn count(tx: &mut Transaction, op: &[Value], key: &CounterKey) -> Vec<Value> {
    let counters = &tx.tables().history.counters;
    if text(&op[1]) == "stats" {
        let members = counters.members(key, int(&op[5]), int(&op[6]) as usize);
        let view = CounterStatsView::new(tx.tables(), BTreeSet::from([*key]));
        let stats = [counters.stats(key), view.stats().get(key).copied()].map(stats_fields);
        return vec![stats[0].clone(), ranges(&counters.holes(key)), json!(members), stats[1].clone()];
    }
    let mark = counters.mark();
    match text(&op[1]) {
        "reset" => tx.reset_counter(key, int(&op[5]), (int(&op[6]), flag(&op[7])), &[]),
        "member" => tx.set_unstored_counter_member(key, int(&op[5]), flag(&op[6])),
        "fill" => {
            let count = op.get(8).and_then(Value::as_i64).map(|count| count as i32);
            tx.fill_counter_hole(key, &(int(&op[5])..=int(&op[6])), &ids(&op[7]), count);
        }
        "confirm" => tx.set_counter_confirmed(key, flag(&op[5])),
        _ => tx.touch_counter(key),
    }
    vec![json!(mark)]
}

fn tag(tx: &mut Transaction, op: &[Value], peer: PeerId, namespace: i32) -> Vec<Value> {
    let key = TagSummaryKey { peer, namespace, tag: int(&op[4]) as u32, thread: op[5].as_i64(), custom_tag: None };
    if text(&op[1]) == "custom" {
        let mut tags: Vec<_> = tx.tables().history.summaries.custom_tags(&key).iter().map(|tag| hex(tag)).collect();
        tags.sort();
        return tags.into_iter().map(Value::String).collect();
    }
    let key = TagSummaryKey { custom_tag: op[6].as_str().map(|_| bytes(&op[6])), ..key };
    if text(&op[1]) == "replace" {
        tx.replace_tag_summary(&key, int(&op[7]), int(&op[8]));
    }
    let summary = tx
        .tag_summary(&key)
        .map(|summary| json!([summary.version, summary.count, summary.max_id, int(&op[9]) <= summary.max_id]));
    vec![json!(summary), json!(TagSummaryView::new(tx.tables(), key).count())]
}

impl Probe {
    pub fn counters(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let peer = PeerId { namespace: 0, id: int(&op[2]).into() };
        match text(&op[1]) {
            "watch" => {
                let count = |view: &UnreadStateView| {
                    json!(view.states().map_or((0, false), |states| (unread_count(states), is_marked_unread(states))))
                };
                let (id, samples) =
                    self.sample(|tables| UnreadStateView::new(&tables.history.read_states, peer), count)?;
                let output = samples.take();
                self.counters = Watch { id: Some(id), samples };
                Ok(output)
            }
            "drain" => Ok(self.counters.samples.take()),
            "stop" => {
                let watch = std::mem::take(&mut self.counters);
                watch.id.into_iter().for_each(|id| self.postbox.unwatch(id));
                Ok(watch.samples.take())
            }
            "tag" | "replace" | "custom" => self.postbox.transaction(|tx| tag(tx, op, peer, int(&op[3]))),
            name @ ("stats" | "reset" | "member" | "fill" | "confirm" | "touch") => {
                let key = CounterKey { peer, thread: op[4].as_i64(), kind: int(&op[3]) };
                let reads = self.postbox.transaction(|tx| count(tx, op, &key))?;
                if name == "stats" {
                    return Ok(reads);
                }
                let mark = long(&reads[0]);
                self.postbox.read(|tables| vec![json!(tables.history.counters.is_changed_since(&key, mark))])
            }
            _ => self.postbox.transaction(|tx| change(tx, op, peer, int(&op[3]))),
        }
    }
}

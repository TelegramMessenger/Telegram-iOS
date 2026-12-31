use std::collections::{BTreeMap, BTreeSet};
use std::rc::Rc;

use postbox_core::counters::{CounterKey, CounterStats, MENTION, POLL_VOTE, REACTION};
use postbox_core::history_holes::{HistoryPart, MessageNamespaces};
use postbox_core::holes::{HolePlace, HoleSpace};
use postbox_core::host::Object;
use postbox_core::id_ranges::IdRanges;
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::{StoreMessage, StoredForward};
use postbox_core::postbox::{Error, Postbox, Transaction};
use postbox_core::seed::Seed;
use postbox_core::tag_summaries::TagSummaryKey;
use postbox_core::tag_views::{InvalidTagSummaries, InvalidTagSummariesView};
use postbox_core::value_box::Options;
use serde_json::{json, Value};

use crate::fixtures;
use crate::objects::{value, COUNTED, MEDIA, PEER, PENDING_READ};
use crate::unread::flag;
use crate::{int, list, long, text, unsupported, Fixtures, Probe};

const IS_IMPORTED: i32 = 1;
const COUNTED_POLL: &str = "counter:pollVote";

fn counter_attribute(kinds: i32) -> Object {
    COUNTED.object(&json!(kinds))
}

fn attribute_kinds(attributes: &[Object]) -> Option<i64> {
    value(attributes.first()?).as_i64()
}

pub fn counter_kinds(attributes: &[Object], media: &[Object]) -> i32 {
    let kinds = attribute_kinds(attributes).unwrap_or(0) as i32;
    let has_poll = media.iter().any(|media| value(media)[1] == COUNTED_POLL);
    kinds | if has_poll { POLL_VOTE } else { 0 }
}

pub fn mark_read(kinds: i32, attributes: &mut Vec<Object>) {
    *attributes = vec![counter_attribute(counter_kinds(attributes, &[]) & !kinds)];
}

pub fn ids(value: &Value) -> Vec<i32> {
    list(value).iter().map(int).collect()
}

pub fn stats_fields(stats: Option<CounterStats>) -> Value {
    stats.map_or(Value::Null, |stats| json!([stats.count, stats.known_members, stats.lowest, stats.is_confirmed]))
}

pub fn ranges(ranges: &IdRanges) -> Value {
    ranges.iter().map(|range| json!([range.start(), range.end()])).collect()
}

fn keys(mut keys: Vec<CounterKey>) -> Value {
    keys.sort_by_key(|key| (key.peer.to_i64(), key.thread.unwrap_or(0), key.kind));
    keys.iter().map(|key| json!([key.peer.to_i64(), key.thread.unwrap_or(0), key.kind])).collect()
}

fn step(tx: &mut Transaction, is_main_process: bool, mark: &mut i64, a: &[Value]) -> Option<Value> {
    let action = text(&a[0]);
    let peer = PeerId::from_i64(a.get(1).and_then(Value::as_i64).unwrap_or(0));
    let id = |place: usize, namespace| MessageId { peer, namespace, id: int(&a[place]) };
    let thread = |place: usize| a.get(place).and_then(Value::as_i64);
    let key = || CounterKey { peer, thread: thread(2), kind: int(&a[3]) };
    let poll = |id: &Value, label: &Value| MEDIA.object(&json!([id, label]));
    let counters = &tx.tables().history.counters;
    let tag = || long(&a[3]) as u32;
    let summary = |namespace| TagSummaryKey { peer, namespace, tag: tag(), thread: thread(2), custom_tag: None };
    let place = || HolePlace::new(peer, 0, thread(2), HoleSpace::Tag(tag()));
    match action {
        "convert" => {
            if flag(&a[1]) {
                tx.tables().metadata.set_message_counters_converted(false);
            }
            if is_main_process {
                tx.convert_tagged_counters();
            }
            return Some(json!(tx.tables().metadata.message_counters_converted()));
        }
        "summary" => tx.replace_tag_summary(&summary(int(&a[4])), int(&a[5]), int(&a[6])),
        "legacy" => return Some(json!(tx.tag_summary(&summary(int(&a[4]))).map(|summary| summary.count))),
        "invalidate" => tx.invalidate_tag_summary(&summary(0)),
        "hole" => tx.add_hole(&place(), &(int(&a[4])..=int(&a[5]))),
        "holes" => return Some(ranges(&tx.holes(&place(), &(1..=12)))),
        "keys" => return Some(keys(counters.all_keys())),
        "list" => return Some(keys(counters.keys(peer))),
        "takeClear" => return Some(keys(counters.take_moved_after_clear(long(&a[1]) as f64))),
        "takeAhead" => {
            let caught_up = int(&a[1]);
            return Some(keys(counters.take_moved_before_catching_up(|_, position| position <= caught_up)));
        }
        "markChanges" => *mark = counters.mark(),
        "changed" => return Some(json!(counters.is_changed_since(&key(), *mark))),
        "version" => return Some(json!(counters.version(&key()))),
        "stats" => {
            let Value::Array(mut stats) = stats_fields(counters.stats(&key())) else { return Some(Value::Null) };
            stats.push(ranges(&counters.holes(&key())));
            stats.push(json!(counters.members(&key(), -1, 0)));
            return Some(Value::Array(stats));
        }
        "peer" => {
            let fixture = PEER.object(&json!([a[1], "Legacy", null, null, false, a[2]]));
            tx.update_peer(peer, |_| Some(fixture));
        }
        "add" | "edit" => {
            let mut message = StoreMessage::new(id(2, int(&a[3])), int(&a[5]));
            message.data.thread = thread(4);
            message.data.tags = long(&a[6]) as u32;
            message.data.author = Some(peer);
            message.data.text = a.get(8).map_or("item", text).to_owned();
            message.data.attributes = vec![counter_attribute(int(&a[7]))];
            if action == "edit" {
                let place = if a.len() > 9 { 9 } else { 2 };
                tx.update_message(id(place, int(&a[3])), |_| Some(message));
                return None;
            }
            message.data.forward = a.get(8).map(|_| StoredForward {
                author: Some(peer),
                source: Some(peer),
                source_message: Some(MessageId { peer, namespace: 0, id: 1 }),
                date: 10,
                signature: Some("author".to_owned()),
                psa_type: None,
                flags: IS_IMPORTED,
            });
            tx.add_messages(vec![message]);
        }
        "get" => {
            return Some(tx.message(id(2, int(&a[3]))).map_or(Value::Null, |message| {
                let signature = message.forward.and_then(|forward| forward.signature);
                json!([message.tags, attribute_kinds(&message.attributes), message.thread, message.text, signature])
            }));
        }
        "hasPending" => {
            let action = tx.tables().history.pending_actions.action(id(2, int(&a[3])), 0);
            return Some(json!(action.is_some()));
        }
        "poll" => {
            let mut message = StoreMessage::new(id(2, 0), int(&a[2]));
            message.data.author = Some(peer);
            message.data.text = "poll".to_owned();
            message.media = vec![poll(&a[3], &a[4])];
            tx.add_messages(vec![message]);
        }
        "updatePoll" => {
            tx.update_media(fixtures::media_id(long(&a[2])), Some(&poll(&a[2], &a[3])));
        }
        "pending" => {
            let action = flag(&a[5]).then(|| PENDING_READ.object(&Value::Null));
            tx.set_pending_action(id(2, int(&a[3])), int(&a[4]) as u32, action);
        }
        "reset" => tx.reset_counter(&key(), int(&a[4]), (int(&a[5]), flag(&a[6])), &ids(&a[7])),
        "member" => tx.set_unstored_counter_member(&key(), int(&a[4]), flag(&a[5])),
        "confirm" => tx.set_counter_confirmed(&key(), flag(&a[4])),
        "forget" => tx.unconfirm_counters(&BTreeSet::from([key()])),
        "delete" => {
            let ids: Vec<_> = ids(&a[2]).into_iter().map(|id| MessageId { peer, namespace: 0, id }).collect();
            tx.delete_messages(&ids, |_| {});
        }
        "range" => tx.delete_message_range(peer, 0, &(int(&a[2])..=int(&a[3])), |_| {}),
        "clear" | "dates" => {
            let timestamps = (action == "dates").then(|| (int(&a[3]), int(&a[4])));
            let part = HistoryPart { peer, thread: thread(2), timestamps, namespaces: MessageNamespaces::All };
            tx.clear_history(&part, |_| {});
        }
        "ahead" => tx.note_counter_write_ahead(key(), int(&a[4])),
        "drop" => tx.drop_counter_write_ahead(&key()),
        "note" => counters.note_clear(key(), long(&a[4]) as f64),
        "touch" => tx.touch_counter(&key()),
        name => unsupported(&format!("convert {name}")),
    }
    None
}

impl Probe {
    pub fn convert(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let converts_mentions_only = op[2].is_string();
        let mut tagged_counters = BTreeMap::from([(MENTION, 32), (REACTION, 2048), (POLL_VOTE, 32768)]);
        tagged_counters.retain(|kind, _| !converts_mentions_only || *kind == MENTION);
        let seed = Seed {
            holes: [(0, [(0, BTreeSet::new())].into())].into(),
            thread_holes: Box::new(|_, _| vec![0]),
            tagged_counters,
            counter_pending_reads: [(0, MENTION), (1, REACTION | POLL_VOTE)].into(),
            ..fixtures::seed()
        };
        let options = Options {
            is_temporary: true,
            is_read_only: false,
            use_caches: true,
            remove_on_error: true,
            encryption: None,
        };
        self.own_databases += 1;
        let path = format!("{}/convert-{}", self.directory, self.own_databases);
        let mut postbox = Postbox::open(&path, options, Rc::<Fixtures>::default(), seed)?;
        postbox.prepare(flag(&op[1]), 0)?;
        let (mut reads, mut mark) = (Vec::new(), 0);
        for actions in &op[2 + usize::from(converts_mentions_only)..] {
            match actions[0][0].as_str() {
                Some("flush") => {
                    postbox.clear_memory_caches();
                    continue;
                }
                Some("invalid") => {
                    let source = InvalidTagSummaries { tag: long(&actions[0][1]) as u32, namespace: 0, peer: None };
                    let view = postbox.read(|tables| InvalidTagSummariesView::new(tables, source))?;
                    reads.push(json!(view.entries().len()));
                    continue;
                }
                _ => {}
            }
            let transact = |tx: &mut Transaction| -> Vec<_> {
                list(actions).iter().filter_map(|action| step(tx, flag(&op[1]), &mut mark, list(action))).collect()
            };
            reads.extend(postbox.transaction(transact)?);
        }
        Ok(reads)
    }
}

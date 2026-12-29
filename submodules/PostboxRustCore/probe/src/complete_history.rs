use std::collections::{BTreeMap, BTreeSet};

use postbox_core::chat_list::ChatInclusion;
use postbox_core::complete_history::CompleteHistory;
use postbox_core::history_holes::{HistoryPart, MessageNamespaces};
use postbox_core::history_metadata::CustomSpace;
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryView};
use postbox_core::holes::{HolePlace, HoleSpace, ALL_IDS};
use postbox_core::id_ranges::IdRanges;
use postbox_core::ids::{IdRange, MessageId, PeerId};
use postbox_core::message::StoreMessage;
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::seed::{HoleTags, Seed};
use serde_json::{json, Value};

use crate::convert::{ids, ranges};
use crate::fixtures::text_message;
use crate::history_checks::put_peer;
use crate::objects::TAG;
use crate::unread::flag;
use crate::{bytes, hex, int, list, long, sample, text, unsupported, Probe, Samples};

const PEER: PeerId = PeerId { namespace: 0, id: 17 };

fn seed(holes: HoleTags) -> Seed {
    Seed {
        chat_namespaces: [0].into(),
        holes,
        tracked_histories: [(0, [0].into())].into(),
        thread_holes: Box::new(|_, _| vec![0]),
        ..Seed::default()
    }
}

fn range(low: &Value, high: &Value) -> IdRange {
    int(low)..=int(high)
}

fn place(peer: PeerId, namespace: i32, [thread, tag, custom_tag]: [&Value; 3]) -> HolePlace {
    let tag = tag.as_u64().map(|tag| tag as u32).filter(|tag| *tag != 0);
    let space = if custom_tag.is_string() { HoleSpace::Custom(bytes(custom_tag), tag) } else { HoleSpace::tag(tag) };
    HolePlace::new(peer, namespace, thread.as_i64(), space)
}

fn message(id: MessageId, timestamp: i32, thread: &Value, tags: &Value, custom_tags: &[Value]) -> StoreMessage {
    let mut message = text_message(id, timestamp, "history");
    message.data.thread = thread.as_i64();
    message.data.tags = long(tags) as u32;
    message.data.attributes = custom_tags.iter().map(|tag| TAG.object(tag)).collect();
    message
}

fn update(tx: &mut Transaction, id: MessageId, message: StoreMessage) {
    tx.update_message(id, |_| Some(message));
}

fn complete(tx: &Transaction, peer: PeerId, namespace: i32) -> Value {
    match tx.complete_history(peer, namespace) {
        None => json!("untracked"),
        Some(CompleteHistory::Unknown) => Value::Null,
        Some(CompleteHistory::Through(id)) => json!(id),
    }
}

fn raise_mark(tx: &mut Transaction, peer: PeerId, thread: &Value, closed: IdRange, id: &Value) -> [Value; 2] {
    let is_raised = tx.raise_thread_fill_mark((peer, 0), long(thread), &IdRanges::from(closed), int(id));
    [json!(is_raised), json!(tx.thread_fill_mark(peer, 0, long(thread)))]
}

fn clear(tx: &mut Transaction, peer: PeerId, thread: &Value, namespaces: MessageNamespaces) {
    tx.clear_history(&HistoryPart { peer, thread: thread.as_i64(), timestamps: None, namespaces }, |_| {});
}

fn index_move(tx: &mut Transaction, peer: PeerId, a: &[Value]) -> Option<Value> {
    let id = |value: &Value, namespace| MessageId { peer, namespace, id: int(value) };
    let place = || place(peer, 0, [&a[1], &a[2], &Value::Null]);
    let plain = |id: MessageId, timestamp| text_message(id, timestamp, "index");
    match text(&a[0]) {
        "add" => tx.add_hole(&place(), &range(&a[3], &a[4])),
        "close" => tx.close_history_range(&place(), &range(&a[3], &a[4])),
        "all" => tx.add_hole_everywhere(peer, 0, &range(&a[1], &a[2])),
        "start" => tx.mark_history_start(id(&a[2], 0), a[1].as_i64()),
        "anchor" => tx.set_complete_history(peer, 0, CompleteHistory::Through(int(&a[1]))),
        "none" => tx.set_complete_history(peer, 0, CompleteHistory::Unknown),
        name @ ("random" | "upper" | "order" | "fill" | "local") => {
            let namespace = if name == "local" { a.get(4).map_or(1, int) } else { 0 };
            let store = |value| message(id(value, namespace), int(value), &a[2], &a[3], &[]);
            let messages = list(&a[1]).iter().map(store).collect();
            match name {
                "order" => tx.add_messages_in_order(messages),
                "upper" => tx.add_newest_messages(messages),
                "fill" => {
                    let place = HolePlace::everywhere(peer, 0, a[2].as_i64());
                    tx.fill_history(messages, &place, &range(&a[4], &a[5]))
                }
                _ => tx.add_messages(messages),
            };
        }
        "tag" => update(tx, id(&a[1], 0), message(id(&a[1], 0), int(&a[1]), &Value::Null, &a[2], &[])),
        "rename" => {
            tx.add_messages(vec![plain(id(&a[1], 1), int(&a[2]))]);
            update(tx, id(&a[1], 1), plain(id(&a[2], 0), int(&a[2])));
        }
        "sent" => {
            tx.add_messages(vec![plain(id(&a[1], 1), int(&a[1]))]);
            update(tx, id(&a[1], 1), plain(id(&a[1], 0), int(&a[1])));
            tx.message_sent_in_place(id(&a[1], 0), flag(&a[2]));
        }
        "mark" => return Some(json!(raise_mark(tx, peer, &a[1], range(&a[2], &a[3]), &a[4]))),
        "clear" => {
            let namespaces = match a.get(2) {
                None => MessageNamespaces::Only([0].into()),
                Some(Value::Null) => MessageNamespaces::All,
                Some(namespace) => MessageNamespaces::Only([int(namespace)].into()),
            };
            clear(tx, peer, &a[1], namespaces);
        }
        "clearTo" => tx.clear_history_through(id(&a[1], 0), |_| {}),
        "holes" => return Some(json!([ranges(&tx.holes(&place(), &range(&a[3], &a[4])))])),
        "rows" => {
            let namespace = int(&a[1]);
            let is_stored = |value: &&Value| tx.message(id(value, namespace)).is_some();
            let ids: Vec<_> = list(&a[2]).iter().filter(is_stored).collect();
            return Some(json!([complete(tx, peer, namespace), ids]));
        }
        name => unsupported(&format!("index {name}")),
    }
    None
}

fn rule_move(tx: &mut Transaction, a: &[Value]) -> Option<Value> {
    let id = |value: &Value| MessageId { peer: PEER, namespace: 0, id: int(value) };
    let place = || place(PEER, 0, [&a[1], &a[2], &a[3]]);
    let rows = |rows: &Value| -> Vec<_> {
        list(rows).iter().map(|row| message(id(&row[0]), int(&row[0]), &row[1], &row[2], list(&row[3]))).collect()
    };
    match text(&a[0]) {
        "open" => tx.add_hole(&place(), &range(&a[4], &a[5])),
        "close" => tx.close_history_range(&place(), &range(&a[4], &a[5])),
        "all" => tx.add_hole_everywhere(PEER, 0, &range(&a[1], &a[2])),
        "holes" => return Some(ranges(&tx.holes(&place(), &range(&a[4], &a[5])))),
        "initialized" => return Some(json!([tx.tables().history.holes.is_prepared(&place())])),
        "anchor" => {
            let complete = a[1].as_i64().map_or(CompleteHistory::Unknown, |id| CompleteHistory::Through(id as i32));
            tx.set_complete_history(PEER, 0, complete);
        }
        "anchorRead" => return Some(json!([complete(tx, PEER, 0)])),
        "store" if a[1] == "order" => drop(tx.add_messages_in_order(rows(&a[2]))),
        "store" => drop(tx.add_messages(rows(&a[2]))),
        "fill" => drop(tx.fill_history(rows(&a[6]), &place(), &range(&a[4], &a[5]))),
        "mark" => return Some(json!(raise_mark(tx, PEER, &a[1], range(&a[2], &a[3]), &a[4]))),
        "markRead" => {
            let mark = tx.thread_fill_mark(PEER, 0, long(&a[1]));
            let place = HolePlace::everywhere(PEER, 0, a[1].as_i64());
            return Some(json!([mark, tx.tables().history.holes.is_prepared(&place)]));
        }
        "clear" => clear(tx, PEER, &a[1], MessageNamespaces::Only([0].into())),
        "clearTo" => tx.clear_history_through(id(&a[1]), |_| {}),
        "rows" => {
            let row = |value: &Value| {
                let message = tx.message(id(value))?;
                let mut custom_tags: Vec<_> = message.custom_tags.iter().map(|tag| hex(tag)).collect();
                custom_tags.sort();
                Some(json!([value, message.thread, message.tags, custom_tags]))
            };
            return Some(list(&a[1]).iter().filter_map(row).collect());
        }
        name => unsupported(&format!("rulegaps {name}")),
    }
    None
}

fn mark_unnamed_tags(tx: &Transaction, peer: PeerId, thread: i64) -> Value {
    let history = &tx.tables().history;
    let known = history.holes.custom_tag_id(&[0xaa]);
    let mark = |(offset, regular_tag)| {
        let space = CustomSpace { thread: Some(thread), tag: known + offset, regular_tag };
        history.metadata.mark_custom_space(peer, space);
        history.holes.custom_tag(known + offset).is_none()
    };
    json!([(1000, None), (1001, Some(2))].map(mark))
}

fn space_move(tx: &mut Transaction, a: &[Value]) -> Option<Value> {
    if a[0] == "reset-cloud-holes" {
        tx.add_hole_in_every_chat(&ids(&a[1]).into_iter().collect(), int(&a[2]));
        return None;
    }
    let peer = PeerId::from_i64(long(&a[1]));
    let namespace = a.get(5).and_then(Value::as_i64).unwrap_or(0) as i32;
    let space = |space: &Value| place(peer, namespace, [&space[0], &space[1], &space[2]]);
    let row = |row: &Value| {
        message(MessageId { peer, namespace: 0, id: int(&row[0]) }, int(&row[1]), &row[2], &row[3], list(&row[4]))
    };
    let thread_tag = || place(peer, 0, [&a[2], &a[3], &Value::Null]);
    match text(&a[0]) {
        "orphan-spaces" => return Some(mark_unnamed_tags(tx, peer, long(&a[2]))),
        "all-ranges" => return Some(ranges(&tx.holes(&HolePlace::everywhere(peer, 0, None), &ALL_IDS))),
        "seeded" => return Some(json!(tx.tables().history.holes.is_prepared(&thread_tag()))),
        "thread-indices" => {
            let history = &tx.tables().history;
            let list = history.list(peer, 0, a[2].as_i64(), Some(long(&a[3]) as u32));
            let found = history.list_in_id_range(&list, &range(&a[4], &a[5]), flag(&a[7]), long(&a[6]) as usize);
            return Some(found.iter().map(|index| index.id.id).collect());
        }
        "anchor" => tx.set_complete_history(peer, 0, CompleteHistory::Through(int(&a[2]))),
        "anchor-read" => return Some(complete(tx, peer, 0)),
        "store" => {
            let messages = list(&a[3]).iter().map(row).collect();
            match text(&a[2]) {
                "ordered" => tx.add_messages_in_order(messages),
                "fill" => {
                    let place = HolePlace { namespace: 0, ..space(&a[4]) };
                    tx.fill_history(messages, &place, &range(&a[5], &a[6]))
                }
                _ => tx.add_messages(messages),
            };
        }
        "retag" => update(tx, MessageId { peer, namespace: 0, id: int(&a[2][0]) }, row(&a[2])),
        "add" => tx.add_hole(&space(&a[2]), &range(&a[3], &a[4])),
        "close" => tx.close_history_range(&space(&a[2]), &range(&a[3], &a[4])),
        "holes" => return Some(ranges(&tx.holes(&space(&a[2]), &range(&a[3], &a[4])))),
        "all" => tx.add_hole_everywhere(peer, 0, &range(&a[2], &a[3])),
        "newest" => return Some(json!(tx.newest_message_id(&space(&a[2]), int(&a[3])))),
        "mark" => return Some(raise_mark(tx, peer, &a[2], range(&a[3], &a[4]), &a[5])[0].clone()),
        "chat" => {
            put_peer(tx, peer, "history peer", false);
            tx.set_chat_inclusion(peer, ChatInclusion::Included { group: 0, pin: None, minimum: Some(1) });
        }
        "initialized" => return Some(json!(tx.tables().history.metadata.is_history_marked(peer))),
        name => unsupported(&format!("spaces {name}")),
    }
    None
}

fn index_seed() -> Seed {
    let tags = |namespace, tags: &[u32]| (namespace, [(0, tags.iter().copied().collect())].into());
    seed([tags(0, &[2, 4]), tags(1, &[])].into())
}

fn require_one_rule_set(name: &str, mode: &Value) {
    if mode != "swift" {
        unsupported(&format!("{name} with a trace of the {mode} rules"));
    }
}

impl Probe {
    pub fn complete_history(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        require_one_rule_set("index", &op[1]);
        let mut postbox = self.own(index_seed())?;
        let mut reads = Vec::new();
        for step in list(&op[3]) {
            reads.extend(postbox.transaction(|tx| index_move(tx, PEER, list(step)))?);
        }
        Ok(vec![json!(reads), json!([]), json!([]), json!([])])
    }

    pub fn history_rules(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        require_one_rule_set("rulegaps", &op[1]);
        let (has_custom_holes, normalizes) = (flag(&op[3]), op.get(5).is_some_and(flag));
        let has_holes = move |thread: Option<i64>| thread != Some(99) && (thread.is_some() || has_custom_holes);
        let seed = Seed {
            thread_holes: Box::new(move |_, thread| if has_holes(thread) { vec![0] } else { Vec::new() }),
            stored_complete_history: Box::new(move |_, _, _, stored| match stored {
                CompleteHistory::Through(10) if normalizes => CompleteHistory::Through(12),
                stored => stored,
            }),
            ..seed([(0, [(0, [2, 4].into())].into())].into())
        };
        let mut postbox = self.own(seed)?;
        let mut reads = Vec::new();
        for step in list(&op[4]) {
            reads.extend(postbox.transaction(|tx| rule_move(tx, list(step)))?);
        }
        Ok(vec![json!(reads), json!([]), json!([])])
    }

    pub fn history_spaces(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let tags: BTreeMap<i32, BTreeSet<u32>> = [(0, [2, 4].into()), (1, [].into())].into();
        let has_holes = |namespace, thread| namespace == 0 && thread != Some(99);
        let seed = Seed {
            thread_holes: Box::new(
                move |namespace, thread| {
                    if has_holes(namespace, thread) {
                        vec![0]
                    } else {
                        Vec::new()
                    }
                },
            ),
            ..seed([(0, tags.clone()), (1, tags)].into())
        };
        let mut postbox = self.own(seed)?;
        let mut reads = Vec::new();
        for step in list(&op[2]) {
            reads.extend(postbox.transaction(|tx| space_move(tx, list(step)))?);
        }
        Ok(reads)
    }

    pub fn first_complete_history(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let calls = Samples::default();
        let (initial, seen) = (op[1].as_i64(), calls.clone());
        let seed = Seed {
            initial_complete_history: Box::new(move |tables, peer, namespace| {
                let top = tables.history.index.top(peer, namespace).map(|index| index.id.id);
                seen.push(json!([peer.to_i64(), namespace, top]));
                initial.map_or(CompleteHistory::Unknown, |id| CompleteHistory::Through(id as i32))
            }),
            ..index_seed()
        };
        let mut postbox = crate::open_kept(&self.directory, "anchor-seed", seed)?;
        let (mut reads, mut shown) = (Vec::new(), Samples::default());
        for step in list(&op[2]) {
            let peer = PeerId { namespace: int(&step[0]), id: long(&step[1]) };
            match text(&step[2]) {
                "watch" => {
                    let view = |tables: &Tables| {
                        let location = tables.chat_location(peer, None);
                        HistoryView::new(tables, HistoryRequest::new(location, HistoryAnchor::Latest, 20))
                    };
                    let rows = |view: &HistoryView| {
                        let snapshot = view.snapshot();
                        json!([crate::history::ids(&snapshot), snapshot.is_loading])
                    };
                    shown = sample(&mut postbox, view, rows)?.1;
                }
                "wait" => {}
                _ => reads.extend(postbox.transaction(|tx| index_move(tx, peer, &list(step)[2..]))?),
            }
        }
        Ok(vec![json!(reads), json!(calls.take()), json!(shown.take())])
    }
}

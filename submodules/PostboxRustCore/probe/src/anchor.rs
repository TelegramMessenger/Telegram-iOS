use std::collections::BTreeMap;

use postbox_core::chat_list::ChatInclusion;
use postbox_core::history::MessageOperation;
use postbox_core::history_entries::Anchor;
use postbox_core::history_input::{HistoryLocation, Namespaces};
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistorySnapshot, HistoryView};
use postbox_core::holes::HolePlace;
use postbox_core::id_ranges::IdRanges;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::threads::{ThreadInfo, ThreadListState, ThreadPosition};
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::history::{ids, update_name};
use crate::objects::PEER;
use crate::unread::flag;
use crate::{int, list, long, text, unsupported, Probe};

const THREAD: i64 = 5;

fn compare(values: &[Value]) -> Vec<Value> {
    let anchor = |value: &Value| match value.as_str() {
        Some("lo") => Anchor::Earliest,
        Some(_) => Anchor::Latest,
        None => {
            let id =
                MessageId { peer: PeerId::from_i64(long(&value[0])), namespace: int(&value[1]), id: int(&value[2]) };
            Anchor::Index(MessageIndex { id, timestamp: int(&value[3]) })
        }
    };
    let anchors: Vec<_> = values.iter().map(anchor).collect();
    let pair = |left: Anchor, right: Anchor| match right {
        Anchor::Index(index) => {
            let order = left.order(index);
            json!([order.is_lt(), order.is_eq(), order.is_lt(), order.is_le()])
        }
        bound => json!([left < bound, left == bound]),
    };
    anchors.iter().map(|left| anchors.iter().map(|right| pair(*left, *right)).collect()).collect()
}

fn index(peer: PeerId, id: i32) -> MessageIndex {
    MessageIndex { id: MessageId { peer, namespace: 0, id }, timestamp: 100 + id }
}

fn observation(snapshot: &HistorySnapshot) -> Value {
    let id = |index: MessageIndex| index.id.id;
    let anchor = match snapshot.anchor {
        Anchor::Earliest => json!("lo"),
        Anchor::Latest => json!("hi"),
        Anchor::Index(index) => json!(index.id.id),
    };
    let partial = snapshot.anchor_only().map(|part| {
        let (below, above) = (part.has_hole_below, part.has_hole_above);
        json!([ids(&part), part.is_anchor_only, part.is_loading, below, above, part.last_read.map(id)])
    });
    json!([
        anchor,
        ids(snapshot),
        snapshot.earlier.map(id),
        snapshot.later.map(id),
        snapshot.has_hole_below,
        snapshot.has_hole_above,
        snapshot.is_loading,
        snapshot.last_read.map(id),
        partial
    ])
}

fn change(tx: &mut Transaction, peer: PeerId, a: &Value) {
    let owner = || a[1].as_i64().map_or(peer, PeerId::from_i64);
    let place = || HolePlace::everywhere(peer, 0, a[1].as_i64());
    match text(&a[0]) {
        "include" => {
            for id in list(&a[1]) {
                let peer = PeerId::from_i64(long(id));
                tx.update_peer(peer, |_| Some(PEER.object(&json!([id, format!("peer-{id}")]))));
                tx.set_chat_inclusion(peer, ChatInclusion::Included { group: 0, pin: None, minimum: None });
            }
        }
        name @ ("put" | "edit") => {
            let messages = list(a)[3..].iter().map(|fields| {
                let index = index(owner(), int(&fields[0]));
                let mut message = text_message(index.id, index.timestamp, text(&fields[3]));
                message.data.grouping_key = fields[1].as_i64();
                message.data.thread = a[2].as_i64();
                message.data.flags = flags::INCOMING | if flag(&fields[2]) { flags::TOP_INDEXABLE } else { 0 };
                message
            });
            let messages: Vec<StoreMessage> = messages.collect();
            if name == "put" {
                tx.add_messages(messages);
            } else {
                for message in messages {
                    let id = MessageId { peer: owner(), namespace: 0, id: message.id.expect("an id") };
                    tx.update_message(id, |_| Some(message));
                }
            }
        }
        "delete" => {
            let ids: Vec<_> = list(&a[2]).iter().map(|id| index(owner(), int(id)).id).collect();
            tx.delete_messages(&ids, |_| {});
        }
        "hole" => tx.add_hole(&place(), &(int(&a[2])..=int(&a[3]))),
        "close" => tx.close_history_range(&place(), &(int(&a[2])..=int(&a[3]))),
        "info" => tx.set_thread_info(peer, long(&a[1]), flag(&a[2]).then(ThreadInfo::default)),
        "boundary" => {
            let boundary = |id: i64| ThreadPosition { timestamp: 0, thread: THREAD, message: id as i32 };
            let state =
                a[1].as_i64().map(|id| ThreadListState { data: Vec::new(), valid_boundary: Some(boundary(id)) });
            tx.set_thread_list_state(peer, state.as_ref());
        }
        name => unsupported(&format!("anchor {name}")),
    }
}

fn supplied(peer: PeerId, spec: &Value) -> HistoryLocation {
    let mut holes = IdRanges::default();
    for range in spec["holes"].as_array().into_iter().flatten() {
        holes.insert(&(int(&range[0])..=int(&range[1])));
    }
    let read = spec["read"].as_i64().map(|id| index(peer, id as i32).id);
    match spec["messages"].as_array() {
        Some(ids) => {
            HistoryLocation::Listed { indices: ids.iter().map(|id| index(peer, int(id))).collect(), holes, read }
        }
        None => HistoryLocation::Comments { peer, thread: THREAD, holes: BTreeMap::from([(0, holes)]), read },
    }
}

fn request(peer: PeerId, config: &Value, location: HistoryLocation) -> HistoryRequest {
    let anchor = match &config["at"] {
        Value::Number(id) => HistoryAnchor::Index(index(peer, id.as_i64().expect("an id") as i32)),
        Value::String(_) => HistoryAnchor::Earliest,
        _ => HistoryAnchor::Latest,
    };
    let ignored = config["ignore"].as_array().into_iter().flatten();
    HistoryRequest {
        ignored_ids: ignored.map(|id| index(peer, int(id)).id).collect(),
        ..HistoryRequest::new(location, anchor, config["count"].as_u64().unwrap_or(20) as usize)
    }
}

fn part(view: &CombinedView) -> Value {
    match &view.parts()[0] {
        CombinedPart::LatestMessages(view) => {
            let row = |(peer, message): (PeerId, &postbox_core::rendered_message::Message)| {
                json!([peer.to_i64(), message.id().id, message.stored.text])
            };
            view.messages().map(row).collect()
        }
        CombinedPart::SavedChatCount(view) => json!([view.count().is_none(), view.count().unwrap_or(0)]),
        CombinedPart::History(view) => observation(&view.snapshot()),
        _ => unreachable!("only requested parts"),
    }
}

impl Probe {
    fn supplied_views(&mut self, peer: PeerId, op: &[Value]) -> Result<Vec<Value>, Error> {
        let (mode, config) = (text(&op[1]), &op[2]);
        let open = |probe: &mut Self, spec: &Value, follows_fill| {
            let mut request = HistoryRequest { follows_fill, ..request(peer, config, supplied(peer, spec)) };
            if mode == "threadId" {
                request.anchor = HistoryAnchor::Message(index(peer, int(&config["at"])).id);
            }
            let view = |tables: &Tables| {
                if mode == "interest" {
                    request.anchor = tables.interest_anchor(&request.location, None);
                }
                HistoryView::new(tables, request)
            };
            probe.sample(view, |view| json!([update_name(view), observation(&view.snapshot())]))
        };
        let (mut id, mut samples) = open(self, config, false)?;
        let mut result = vec![json!(samples.take())];
        for batch in &op[3..] {
            if batch.is_object() {
                self.postbox.unwatch(id);
                (id, samples) = open(self, batch, true)?;
            } else {
                self.postbox.transaction(|tx| list(batch).iter().for_each(|action| change(tx, peer, action)))?;
            }
            result.push(json!(samples.take()));
        }
        self.postbox.unwatch(id);
        Ok(result)
    }

    pub fn anchor(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let mode = text(&op[1]);
        if mode == "compare" {
            return Ok(compare(list(&op[2])));
        }
        let config = &op[2];
        let peer = PeerId { namespace: config["namespace"].as_i64().unwrap_or(0) as i32, id: 71 };
        let chat = HistoryLocation::Chat { peer, thread: config["thread"].as_i64() };
        let key = match mode {
            "tx" => {
                self.postbox.transaction(|tx| op[3..].iter().for_each(|action| change(tx, peer, action)))?;
                return Ok(Vec::new());
            }
            "danglingTop" => {
                let id = index(peer, 4).id;
                let stored = self.postbox.read(|tables| tables.history.message(id))?.expect("a message");
                self.postbox.transaction(|tx| tx.delete_messages(&[id], |_| {}))?;
                return self.postbox.transaction(|tx| {
                    let newest = &tx.tables().history.newest_indexed;
                    newest.replay(&BTreeMap::from([(peer, vec![MessageOperation::Insert(Box::new(stored))])]));
                    vec![json!(newest.get(peer, 0, None).map(|id| id.id)), json!(tx.message(id).is_none())]
                });
            }
            "messages" => {
                let skipped = config["skip"].as_array();
                let request = HistoryRequest {
                    ignored_timestamps: skipped.map(|ids| 100 + int(&ids[0])..=100 + int(&ids[1])),
                    namespaces: Namespaces::Only([0].into()),
                    ..request(peer, config, supplied(peer, config))
                };
                let snapshot = self.postbox.read(|tables| HistoryView::new(tables, request).snapshot())?;
                return Ok(list(&observation(&snapshot)).to_vec());
            }
            "interest" | "thread" | "threadId" => return self.supplied_views(peer, op),
            "tagged" => {
                let request = HistoryRequest { newest_indexed: [0].into(), ..request(peer, config, chat) };
                let row = |view: &HistoryView| {
                    let newest: Vec<_> = view.newest_indexed().map(|message| message.id().id).collect();
                    json!([ids(&view.snapshot()), newest])
                };
                let view = |tables: &Tables| HistoryView::new(tables, request);
                return self.observe(view, row, &op[3..], |tx, a| change(tx, peer, a));
            }
            "top" => {
                ViewKey::LatestMessages(list(&config["peers"]).iter().map(|id| PeerId::from_i64(long(id))).collect())
            }
            "stats" => ViewKey::SavedChatCount(peer),
            "combined" => {
                let request = HistoryRequest { wants_holes_filled: false, ..request(peer, config, chat) };
                ViewKey::History(Box::new(request))
            }
            name => unsupported(&format!("anchor {name}")),
        };
        self.observe(|tables| CombinedView::new(tables, &[key]), part, &op[3..], |tx, a| change(tx, peer, a))
    }
}

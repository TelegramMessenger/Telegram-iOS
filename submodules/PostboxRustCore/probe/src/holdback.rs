use std::cmp::Ordering;

use postbox_core::history_entries::{count_to_anchor, Anchor};
use postbox_core::history_input::Namespaces;
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistorySnapshot, HistoryView, SnapshotEntry};
use postbox_core::holes::HoleSpace;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::read_states::{PeerReadStates, ReadState};
use postbox_core::threads::ThreadInfo;
use postbox_core::typing_drafts::TypingDraft;
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::history::{change_holes, ids, update_name};
use crate::objects::{PEER, REPLY, TAG};
use crate::{bytes, int, list, long, text, Probe};

const AUTHOR: PeerId = PeerId { namespace: 0, id: 910 };

fn index(peer: PeerId, id: i32) -> MessageIndex {
    MessageIndex { id: MessageId { peer, namespace: 0, id }, timestamp: id * 10 }
}

fn put(tx: &mut Transaction, peer: PeerId, a: &Value) {
    let options = &a[2];
    let is_set = |name: &str| options[name].as_bool() == Some(true);
    let messages = list(&a[1]).iter().map(|number| {
        let index = index(peer, int(number));
        let content = options["text"].as_str().map_or_else(|| format!("m{number}"), str::to_owned);
        let mut message = text_message(index.id, index.timestamp, &content);
        let data = &mut message.data;
        let reply = options["reply"].as_i64().map(|id| REPLY.object(&json!([peer.to_i64(), id])));
        let custom = options["custom"].as_str().map(|tag| TAG.object(&json!(tag)));
        data.attributes = reply.into_iter().chain(custom).collect();
        data.flags = if is_set("pending") {
            flags::UNSENT
        } else if is_set("out") {
            0
        } else {
            flags::INCOMING
        };
        data.grouping_key = options["group"].as_i64();
        data.thread = options["thread"].as_i64();
        data.tags = options["tag"].as_u64().unwrap_or(0) as u32;
        data.author = Some(AUTHOR);
        message
    });
    tx.add_messages(messages.collect());
}

fn perform(tx: &mut Transaction, peer: PeerId, a: &Value) {
    let ids =
        |value: &Value| list(value).iter().map(|id| MessageId { peer, namespace: 0, id: int(id) }).collect::<Vec<_>>();
    match text(&a[0]) {
        "peers" => {
            for (id, title) in [(peer, "chat"), (AUTHOR, "sender")] {
                let value = PEER.object(&json!([id.to_i64(), title]));
                tx.update_peer(id, |_| Some(value));
            }
        }
        "put" => put(tx, peer, a),
        "delete" => tx.delete_messages(&ids(&a[1]), |_| {}),
        "move" => {
            let except = ids(&a[2]).into_iter().collect();
            tx.move_unsent_messages(MessageId { peer, namespace: 0, id: int(&a[1]) }, &except, int(&a[3]));
        }
        "draft" => {
            let thread = a[1].as_i64();
            let draft = a[2].as_str().map(|text| TypingDraft {
                id: 42,
                namespace: 0,
                thread,
                author: AUTHOR,
                timestamp: 35,
                text: text.to_owned(),
                attributes: Vec::new(),
                is_stopped: false,
            });
            tx.update_typing_draft((peer, thread), |_| draft);
        }
        "info" => {
            let info = ThreadInfo { max_outgoing_read: int(&a[2]), ..ThreadInfo::default() };
            tx.set_thread_info(peer, long(&a[1]), Some(info));
        }
        _ => change_holes(tx, peer, a),
    }
}

fn read_edges(snapshot: &HistorySnapshot, peer: PeerId, reads: &Value) -> Value {
    let read = |pair: &Value| {
        let state = ReadState::ids(int(pair.get(0)?), 0, 100, int(&pair[1]), false);
        let index = snapshot.last_read_with(&[(peer, PeerReadStates::from([(0, state)]))].into())?;
        Some([index.id.id, index.timestamp])
    };
    json!([
        ids(snapshot),
        snapshot.entries.iter().map(|entry| entry.location().map(|location| location.index)).collect::<Vec<_>>(),
        snapshot.is_anchor_only,
        snapshot.earlier.map(|index| index.id.id),
        snapshot.later.map(|index| index.id.id),
        list(reads).iter().map(read).collect::<Vec<_>>()
    ])
}

fn search(entries: &[SnapshotEntry], peer: PeerId, query: &Value) -> Value {
    let anchor = match query.as_str() {
        Some("lo") => Anchor::Earliest,
        Some(_) => Anchor::Latest,
        None => Anchor::Index(index(peer, int(query))),
    };
    let found = count_to_anchor(entries, anchor, SnapshotEntry::index) as i64 - 1;
    let is_covered = |entry: &SnapshotEntry| anchor.order_in((peer, 0), entry.index()) != Ordering::Greater;
    let covered: Vec<_> = entries.iter().map(is_covered).collect();
    json!([found, found, found, found, found, covered])
}

fn observation(view: &HistoryView, peer: PeerId, mode: &str, options: &Value) -> Value {
    let snapshot = view.snapshot();
    let entries = || snapshot.entries.iter();
    match mode {
        "read" => {
            let edges = |snapshot: &HistorySnapshot| read_edges(snapshot, peer, &options["reads"]);
            json!([edges(&snapshot), snapshot.anchor_only().as_ref().map(edges)])
        }
        "search" => list(&options["queries"]).iter().map(|query| search(&snapshot.entries, peer, query)).collect(),
        "reply" => {
            let row = |entry: &SnapshotEntry| {
                let message = &entry.entry.message;
                let targets = message.associated_ids.iter();
                let texts =
                    targets.clone().map(|id| message.associated_messages.get(id).map(|message| &message.stored.text));
                json!([message.id().id, targets.map(|id| id.id).collect::<Vec<_>>(), texts.collect::<Vec<_>>()])
            };
            entries().map(row).collect()
        }
        "time" => entries().map(|entry| json!([entry.index().id.id, entry.index().timestamp])).collect(),
        "groups" => {
            let group = |entry: &SnapshotEntry| entry.entry.message.stored.group_stable_id;
            let row = |entry: &SnapshotEntry| {
                let members = entries().filter(|other| group(entry).is_some() && group(entry) == group(other));
                json!([entry.index().id.id, members.map(|entry| entry.index().id.id).collect::<Vec<_>>()])
            };
            entries().map(row).collect()
        }
        "text" => entries().map(|entry| json!([entry.entry.message.stored.text, entry.is_read])).collect(),
        "positions" => {
            let row = |entry: &SnapshotEntry| {
                let location = entry.location();
                json!([
                    entry.index().id.id,
                    location.map(|location| location.index),
                    location.map(|location| location.count)
                ])
            };
            entries().map(row).collect()
        }
        _ => json!(ids(&snapshot)),
    }
}

impl Probe {
    pub fn holdback(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let (mode, options) = (text(&op[1]).to_owned(), op[2].clone());
        let peer = PeerId { namespace: if mode == "gap" { 3 } else { 0 }, id: 909 };
        self.postbox.transaction(|tx| list(&op[3]).iter().for_each(|a| perform(tx, peer, a)))?;
        let anchor = match &options["at"] {
            Value::Number(_) => HistoryAnchor::Index(index(peer, int(&options["at"]))),
            Value::String(name) if name == "lo" => HistoryAnchor::Earliest,
            _ => HistoryAnchor::Latest,
        };
        let tag = options["tag"].as_u64().map(|tag| tag as u32);
        let space = match options["custom"].as_str() {
            Some(_) => HoleSpace::Custom(bytes(&options["custom"]), tag),
            None => tag.map_or(HoleSpace::Everywhere, HoleSpace::Tag),
        };
        let is_set = |name: &str| options[name].as_bool() == Some(true);
        let kept = options["keep"].as_array().into_iter().flatten();
        let view = |tables: &Tables| {
            let location = tables.chat_location(peer, options["thread"].as_i64());
            let request = HistoryRequest {
                space,
                namespaces: Namespaces::Only([0].into()),
                completes_groups: is_set("expand"),
                has_positions: is_set("positions"),
                kept_ids: kept.map(|id| MessageId { peer, namespace: 0, id: int(id) }).collect(),
                ..HistoryRequest::new(location, anchor, options["count"].as_u64().unwrap_or(20) as usize)
            };
            HistoryView::new(tables, request)
        };
        let shown = options.clone();
        let snapshot = move |view: &HistoryView| json!([update_name(view), observation(view, peer, &mode, &shown)]);
        self.observe(view, snapshot, &op[4..], |tx, a| perform(tx, peer, a))
    }
}

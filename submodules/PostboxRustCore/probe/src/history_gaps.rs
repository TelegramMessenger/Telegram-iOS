use postbox_core::chat_list::ChatInclusion;
use postbox_core::history_entries::{HoleDirection, ViewHole};
use postbox_core::history_input::{HistoryLocation, Namespaces};
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryView};
use postbox_core::holes::{HolePlace, HoleSpace};
use postbox_core::id_ranges::IdRanges;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::postbox::{Error, Tables, Transaction};
use postbox_core::read_states::ReadState;
use serde_json::{json, Value};

use crate::fixtures::text_message;
use crate::history::ids;
use crate::{int, list, text, unsupported, Probe};

const PEER: PeerId = PeerId { namespace: 3, id: 516 };
const THREAD: i64 = 8;
const EARLIER: PeerId = PeerId { namespace: 3, id: 811 };
const LATER: PeerId = PeerId { namespace: 3, id: 812 };

fn id(value: &Value) -> MessageId {
    MessageId { peer: PEER, namespace: 0, id: int(value) }
}

fn index(value: &Value) -> MessageIndex {
    MessageIndex { id: id(value), timestamp: int(value) * 10 }
}

fn message(fields: &Value) -> StoreMessage {
    let number = int(&fields[0]);
    let mut message = text_message(id(&fields[0]), fields.get(1).map_or(number * 10, int), &format!("m{number}"));
    message.data.flags = flags::INCOMING;
    message.data.tags = fields.get(2).map_or(1, int) as u32;
    message.data.thread = Some(THREAD);
    message.data.grouping_key = fields.get(3).map(crate::long);
    message
}

fn request(spec: &Value) -> HistoryRequest {
    let mut holes = IdRanges::default();
    for hole in spec["holes"].as_array().into_iter().flatten().map(int) {
        holes.insert(&(hole..=hole));
    }
    let location = match spec["input"].as_str() {
        Some("thread") => HistoryLocation::Chat { peer: PEER, thread: Some(THREAD) },
        Some("chat") => HistoryLocation::Chat { peer: PEER, thread: None },
        Some("list") => HistoryLocation::Listed {
            indices: list(&spec["list"]).iter().map(index).collect(),
            holes: IdRanges::default(),
            read: None,
        },
        _ => HistoryLocation::Comments {
            peer: PEER,
            thread: THREAD,
            holes: [(0, holes)].into(),
            read: spec.get("read").map(id),
        },
    };
    let anchor = match (&spec["at"], &spec["message"]) {
        (at @ Value::Number(_), _) => HistoryAnchor::Index(index(at)),
        (_, message @ Value::Number(_)) => HistoryAnchor::Message(id(message)),
        (at, _) if at == "unread" => HistoryAnchor::Unread,
        (at, _) if at == "lo" => HistoryAnchor::Earliest,
        _ => HistoryAnchor::Latest,
    };
    HistoryRequest {
        space: HoleSpace::tag(spec.get("tag").map(|tag| int(tag) as u32)),
        namespaces: Namespaces::Except([1].into()),
        completes_groups: spec["expand"] == true,
        ..HistoryRequest::new(location, anchor, spec.get("count").map_or(12, int) as usize)
    }
}

fn described(hole: ViewHole) -> Value {
    let ViewHole { namespace, thread, direction, .. } = hole;
    let peer = format!("3:Id(rawValue: {})", hole.peer.id);
    let id = |id| format!("{peer}:{namespace}_{id}");
    let thread = thread.map_or_else(|| "nil".to_owned(), |thread| format!("Optional({thread})"));
    let direction = match direction {
        HoleDirection::Range { start, end } => format!("range({}, {})", id(start), id(end)),
        HoleDirection::Around(around) => format!("aroundId({})", id(around)),
    };
    json!([format!("peer(peerId: {peer}, namespace: {namespace}, threadId: {thread})"), direction])
}

fn sampled(tables: &Tables, spec: &Value) -> Value {
    let mut view = HistoryView::new(tables, request(spec));
    if spec["refresh"] == true {
        view.reset(tables);
    }
    let hole = view.hole().map(|hole| match hole.direction {
        _ if spec["describe"] == true => described(hole),
        HoleDirection::Range { start, end } => json!([[start, end], 100]),
        HoleDirection::Around(id) => json!([[id], 100]),
    });
    let view = view.snapshot();
    let read = view.last_read.map(|index| index.id.id);
    json!([ids(&view), view.has_hole_below, view.has_hole_above, view.is_loading, read, hole])
}

fn joined_index(id: i32) -> MessageIndex {
    let peer = if id == 1 { EARLIER } else { LATER };
    MessageIndex { id: MessageId { peer, namespace: 0, id }, timestamp: id * 10 }
}

fn put_joined(tx: &mut Transaction) {
    let messages = [1, 2, 3].map(|id| {
        let index = joined_index(id);
        let mut message = text_message(index.id, index.timestamp, "text");
        message.data.tags = 1;
        message.data.grouping_key = (id > 1).then_some(71);
        message
    });
    tx.add_messages(messages.into());
    for peer in [EARLIER, LATER] {
        tx.close_history_range(&HolePlace::new(peer, 0, None, HoleSpace::Everywhere), &(1..=i32::MAX - 1));
    }
}

fn joined(anchor: HistoryAnchor) -> HistoryRequest {
    HistoryRequest::new(HistoryLocation::Joined { peer: LATER, earlier: Some(joined_index(1).id) }, anchor, 10)
}

fn listed(read: i32) -> HistoryRequest {
    let indices = [1, 2, 3].map(joined_index).into();
    let location = HistoryLocation::Listed { indices, holes: IdRanges::default(), read: Some(joined_index(read).id) };
    HistoryRequest::new(location, HistoryAnchor::Latest, 10)
}

impl Probe {
    pub fn history_audit(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        self.postbox.transaction(put_joined)?;
        let hole = |peer, id: i32| (HolePlace::new(peer, 0, None, HoleSpace::Everywhere), id..=id);
        match text(&op[1]) {
            "unread" => {
                self.postbox.transaction(|tx| {
                    tx.set_chat_inclusion(LATER, ChatInclusion::Included { group: 0, pin: None, minimum: None });
                    let state = ReadState::ids(2, 2, 3, 1, false);
                    tx.reset_read_states(&[(LATER, [(0, state)].into())].into());
                    let (place, range) = hole(LATER, 2);
                    tx.add_hole(&place, &range);
                })?;
                let view = self.postbox.read(|tables| HistoryView::new(tables, joined(HistoryAnchor::Unread)))?;
                let view = view.snapshot();
                Ok(vec![
                    json!(view.is_loading),
                    json!(view.has_hole_below),
                    json!(view.has_hole_above),
                    json!(ids(&view)),
                ])
            }
            "external" => self.postbox.read(|tables| {
                let fixed = [(LATER, [(0, ReadState::ids(0, 0, 3, 3, false))].into())].into();
                let requests = [listed(2), HistoryRequest { read_states: Some(fixed), ..listed(2) }, listed(0)];
                let [view, fixed, unread] = requests.map(|request| HistoryView::new(tables, request).snapshot());
                let read: Vec<_> = view.entries.iter().map(|entry| entry.is_read).collect();
                let last_reads = [&view, &fixed, &unread].map(|view| view.last_read.map(|index| index.id.id));
                [json!(ids(&view)), json!(read)].into_iter().chain(last_reads.map(|id| json!(id))).collect()
            }),
            "distance" => {
                let mut nearest = Vec::new();
                for id in [8, 2, 8] {
                    self.postbox.transaction(|tx| {
                        for (place, range) in [hole(LATER, id), hole(EARLIER, 7)] {
                            tx.add_hole(&place, &range);
                        }
                    })?;
                    let request = HistoryRequest { clips_holes: false, ..joined(HistoryAnchor::Earliest) };
                    let view = self.postbox.read(|tables| HistoryView::new(tables, request))?;
                    nearest.push(json!(view.hole().map(|hole| match hole.direction {
                        HoleDirection::Range { start, .. } | HoleDirection::Around(start) => start,
                    })));
                    self.postbox.transaction(|tx| {
                        let (place, range) = hole(LATER, id);
                        tx.close_history_range(&place, &range);
                    })?;
                }
                Ok(nearest)
            }
            name => unsupported(&format!("historyaudit {name}")),
        }
    }

    pub fn history_gaps(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        if op[1] != "views" {
            unsupported(&format!("historygaps {}", text(&op[1])));
        }
        self.postbox.transaction(|tx| {
            tx.add_messages(list(&op[2]).iter().map(message).collect());
        })?;
        self.postbox.read(|tables| list(&op[3]).iter().map(|spec| sampled(tables, spec)).collect())
    }
}

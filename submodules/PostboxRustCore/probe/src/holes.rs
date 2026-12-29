use postbox_core::history_entries::HoleDirection;
use postbox_core::history_input::Namespaces;
use postbox_core::history_view::{HistoryAnchor, HistoryRequest, HistoryView};
use postbox_core::holes::{HolePlace, HoleSpace};
use postbox_core::ids::{IdRange, MessageId, PeerId};
use postbox_core::interest_view::{InterestKey, InterestView};
use postbox_core::message::flags;
use postbox_core::postbox::{Error, Transaction};
use postbox_core::read_states::{ReadPosition, ReadState};
use serde_json::{json, Value};

use crate::fixtures::{interest_media_id, text_message, title};
use crate::history::ids;
use crate::objects::{value, INTEREST_MEDIA, PEER};
use crate::{bytes, int, list, long, text, unsupported, Probe, Watch};

pub fn space(value: &Value) -> HoleSpace {
    match list(value) {
        [] => HoleSpace::Everywhere,
        [Value::String(_), mask @ ..] => {
            HoleSpace::Custom(bytes(&value[0]), mask.first().and_then(Value::as_u64).map(|mask| mask as u32))
        }
        [mask, ..] => HoleSpace::Tag(long(mask) as u32),
    }
}

fn name(space: &HoleSpace) -> String {
    match space {
        HoleSpace::Tag(tag) => format!(".tag{tag}"),
        _ => ".everywhere".to_owned(),
    }
}

fn fields(range: &IdRange) -> Value {
    json!([range.start(), range.end()])
}

fn snapshot(view: &InterestView) -> Value {
    let hole = view.hole().map(|hole| {
        let direction = match hole.direction {
            HoleDirection::Range { start, end } => json!(["range", start.min(end), start.max(end)]),
            HoleDirection::Around(id) => json!(["around", id]),
        };
        json!([hole.peer.id, hole.namespace, hole.thread, direction])
    });
    let items = view.media().iter().map(|item| {
        json!([item.index.id.id, value(&item.media)[1].clone(), title(Some(&item.peer)), item.is_author_contact])
    });
    json!([hole, items.collect::<Vec<_>>()])
}

impl Probe {
    pub fn holes(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.postbox.transaction(|tx| {
                let mut reads = Vec::new();
                op[2..].iter().for_each(|action| perform(action, tx, &mut reads));
                reads
            }),
            "interest" => {
                self.holes.stop(&mut self.postbox);
                let peer = PeerId { namespace: 3, id: long(&op[2]) };
                let count = long(&op[5]) as usize;
                let key = InterestKey { peer, thread: op[4].as_i64(), namespace: int(&op[3]), count };
                self.holes = Watch::from(self.sample(|tables| InterestView::new(tables, key), snapshot)?);
                Ok(self.holes.samples.take())
            }
            name @ ("drain" | "stop") => {
                if name == "stop" {
                    self.holes.stop(&mut self.postbox);
                }
                Ok(self.holes.samples.take())
            }
            "tagView" => {
                let snapshot = self.postbox.read(|tables| {
                    let location = tables.chat_location(PeerId { namespace: 3, id: long(&op[2]) }, op[4].as_i64());
                    let request = HistoryRequest {
                        space: space(&op[5]),
                        namespaces: Namespaces::Only([int(&op[3])].into()),
                        ..HistoryRequest::new(location, HistoryAnchor::Latest, 20)
                    };
                    HistoryView::new(tables, request).snapshot()
                })?;
                Ok(vec![json!(snapshot.is_loading), json!(ids(&snapshot))])
            }
            name => unsupported(&format!("holes {name}")),
        }
    }
}

fn perform(a: &Value, tx: &mut Transaction, reads: &mut Vec<Value>) {
    let peer = PeerId { namespace: 3, id: long(&a[1]) };
    let thread = || a[3].as_i64();
    let id = |value: i32| MessageId { peer, namespace: int(&a[2]), id: value };
    let place = || HolePlace::new(peer, int(&a[2]), thread(), space(&a[4]));
    let range = || int(&a[5])..=int(&a[6]);
    let message = |value: i32| {
        let mut message = text_message(id(value), 1000 + value, "message");
        message.data.thread = thread();
        message.data.flags = flags::INCOMING;
        message
    };
    match text(&a[0]) {
        "open" => tx.add_hole(&place(), &range()),
        "close" => tx.close_history_range(&place(), &range()),
        "all" => tx.add_hole_everywhere(peer, int(&a[2]), &range()),
        "start" => tx.mark_history_start(id(int(&a[4])), thread()),
        "list" => reads.push(tx.holes(&place(), &range()).iter().map(|range| fields(&range)).collect()),
        "initialized" => reads.push(json!(tx.tables().history.holes.is_prepared(&place()))),
        "contains" => {
            let holes = tx.holes_with(id(int(&a[4])), thread());
            reads.push(Value::Object(holes.iter().map(|(space, range)| (name(space), fields(range))).collect()));
        }
        name @ ("messages" | "upper") => {
            let messages = (int(&a[4])..=int(&a[5])).map(message).collect();
            if name == "upper" {
                tx.add_newest_messages(messages);
            } else {
                tx.add_messages(messages);
            }
        }
        "peer" => {
            let value = PEER.object(&json!([peer.to_i64(), a[2]]));
            tx.update_peer(peer, |_| Some(value));
        }
        name @ ("message" | "edit") => {
            let id = id(int(&a[4]));
            let mut message = message(id.id);
            message.media = list(&a[5]).iter().map(|media| INTEREST_MEDIA.object(media)).collect();
            if name == "edit" {
                tx.update_message(id, |_| Some(message));
            } else {
                tx.add_messages(vec![message]);
            }
        }
        "updateMedia" => {
            let update = a[3].as_str().map(|_| INTEREST_MEDIA.object(&json!([a[2], a[3]])));
            tx.update_media(interest_media_id(long(&a[2])), update.as_ref());
        }
        "readState" => {
            let position = ReadPosition::Ids { incoming: int(&a[3]), outgoing: int(&a[3]), known: int(&a[4]) };
            let state = ReadState { position, count: int(&a[5]), is_marked_unread: false };
            tx.reset_read_states(&[(peer, [(int(&a[2]), state)].into())].into());
        }
        "applyRead" => tx.read_incoming(id(int(&a[3]))),
        name => unsupported(&format!("holes {name}")),
    }
}

use std::collections::BTreeMap;

use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::{flags, StoreMessage};
use postbox_core::message_ids::{FailedView, UnsentView};
use postbox_core::operation_log::{LogEntry, LogEntryUpdate, MergedIndexUpdate, MergedLogView};
use postbox_core::pending_actions::{PendingAction, SummaryKey};
use postbox_core::postbox::{Error, Transaction, ViewId};
use postbox_core::view::{CombinedPart, CombinedView, ViewKey};
use serde_json::{json, Value};

use crate::objects::{value, PAYLOAD};
use crate::{int, list, long, text, Probe, Samples};

pub type Watches = BTreeMap<String, (ViewId, Samples)>;

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(text(value).parse().expect("peer id"))
}

fn message_id(value: &Value) -> MessageId {
    MessageId { peer: peer(&value[0]), namespace: int(&value[1]), id: int(&value[2]) }
}

fn id_fields<'a>(ids: impl IntoIterator<Item = &'a MessageId>) -> Value {
    ids.into_iter().map(|id| json!([id.peer.to_i64().to_string(), id.namespace, id.id])).collect()
}

fn message(id: MessageId, state: &str) -> StoreMessage {
    let mut message = StoreMessage::new(id, 1000 + id.id);
    message.data.text = "queue fixture".to_owned();
    message.data.flags = match state {
        "sent" => 0,
        "unsent" => flags::UNSENT,
        "sending" => flags::UNSENT | flags::SENDING,
        "failed" => flags::FAILED,
        "failed-unsent" => flags::FAILED | flags::UNSENT,
        _ => panic!("unknown message state {state}"),
    };
    message
}

fn payload(value: &Value) -> Vec<u8> {
    PAYLOAD.object(value)
}

fn payload_text(object: &[u8]) -> Value {
    value(object)
}

fn log_fields(entry: &LogEntry) -> Value {
    let peer = entry.peer.to_i64().to_string();
    json!([peer, entry.local_index, entry.merged_index, payload_text(&entry.contents)])
}

fn kind(value: &Value) -> u32 {
    long(value) as u32
}

fn summary_key(a: &[Value]) -> SummaryKey {
    SummaryKey { kind: kind(&a[0]), peer: peer(&a[1]), namespace: int(&a[2]) }
}

fn pending_fields(entries: &[PendingAction]) -> Value {
    let fields = |PendingAction { id, action }: &PendingAction| {
        json!([id.peer.to_i64().to_string(), id.namespace, id.id, payload_text(action)])
    };
    entries.iter().map(fields).collect()
}

fn part_result(part: &CombinedPart) -> Value {
    match part {
        CombinedPart::PendingActions(view) => pending_fields(view.entries()),
        CombinedPart::PendingActionsSummary(view) => json!(view.count()),
        _ => panic!("unknown operations view"),
    }
}

impl Probe {
    fn stop_ops(&mut self, name: &str) {
        if let Some((id, _)) = self.ops.remove(name) {
            self.postbox.unwatch(id);
        }
    }

    pub fn ops(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "watch" => self.watch_ops(op),
            "drain" => Ok(op[2..].iter().map(|name| Value::Array(self.ops[text(name)].1.take())).collect()),
            "unwatch" => {
                op[2..].iter().for_each(|name| self.stop_ops(text(name)));
                Ok(Vec::new())
            }
            "tx" => self.postbox.transaction(|transaction| {
                let mut reads = Vec::new();
                op[2..].iter().for_each(|action| perform(action, transaction, &mut reads));
                reads
            }),
            name => panic!("unknown operations request {name}"),
        }
    }

    fn watch_ops(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let name = text(&op[3]);
        self.stop_ops(name);
        let samples = Samples::default();
        let record = samples.clone();
        let id = match text(&op[2]) {
            "merged" => {
                let filter = (!op[5].is_null()).then(|| peer(&op[5]));
                let (tag, limit) = (long(&op[4]) as u8, long(&op[6]) as usize);
                self.postbox.watch(
                    |tables| MergedLogView::new(&tables.operation_log, tag, filter, limit),
                    move |view| record.push(view.entries().iter().map(log_fields).collect()),
                )?
            }
            "unsent" => self.postbox.watch(
                |tables| UnsentView::new(&tables.history.unsent),
                move |view| record.push(id_fields(view.ids())),
            )?,
            "failed" => self.postbox.watch(
                |tables| FailedView::new(&tables.history.failed, peer(&op[4])),
                move |view| record.push(id_fields(view.ids())),
            )?,
            name => {
                let key = match name {
                    "pending" => ViewKey::PendingActions(kind(&op[4])),
                    "summary" => ViewKey::PendingActionsSummary(summary_key(&op[4..])),
                    _ => crate::unsupported(&format!("ops watch {name}")),
                };
                self.postbox.watch(
                    |tables| CombinedView::new(tables, &[key]),
                    move |view| record.push(part_result(&view.parts()[0])),
                )?
            }
        };
        self.ops.insert(name.to_owned(), (id, samples.clone()));
        Ok(samples.take())
    }
}

fn perform(a: &Value, tx: &mut Transaction, reads: &mut Vec<Value>) {
    let log = || (peer(&a[1]), long(&a[2]) as u8);
    match text(&a[0]) {
        "log-next" => {
            let (peer, tag) = log();
            reads.push(json!(tx.tables().operation_log.next_local_index(peer, tag)));
        }
        "log-reset" => {
            let (peer, tag) = log();
            tx.reset_log(peer, tag, int(&a[3]));
        }
        "log-add" => {
            let (peer, tag) = log();
            let index = (!a[3].is_null()).then(|| int(&a[3]));
            let merged = a[4].as_bool().unwrap_or_else(|| long(&a[4]) != 0);
            tx.add_log_entry(peer, tag, index, merged, payload(&a[5]));
        }
        "log-list" => {
            let (peer, tag) = log();
            let limit = long(&a[3]) as usize;
            let mut entries = Vec::new();
            tx.tables().operation_log.entries(peer, tag, i32::MAX, |entry| {
                entries.push(log_fields(&entry));
                limit == 0 || entries.len() < limit
            });
            reads.push(Value::Array(entries));
        }
        "log-update" => {
            let (peer, tag) = log();
            let merged_index = match text(&a[4]) {
                "keep" => MergedIndexUpdate::Keep,
                "remove" => MergedIndexUpdate::Remove,
                "move" => MergedIndexUpdate::Move,
                name => panic!("unknown merged index update {name}"),
            };
            let contents = a[5].as_str().map(|_| payload(&a[5]));
            tx.update_log_entry(peer, tag, int(&a[3]), |entry| {
                reads.push(entry.map_or(Value::Null, log_fields));
                LogEntryUpdate { merged_index, contents }
            });
        }
        "log-remove" => {
            let (peer, tag) = log();
            reads.push(json!(tx.remove_log_entry(peer, tag, int(&a[3]))));
        }
        "log-cut" => {
            let (peer, tag) = log();
            tx.remove_log_entries_up_to(peer, tag, int(&a[3]));
        }
        "log-clear" => {
            let (peer, tag) = log();
            tx.remove_log_entries_up_to(peer, tag, i32::MAX);
        }
        "add" => {
            tx.add_messages(vec![message(message_id(&a[1]), text(&a[2]))]);
        }
        "update" => {
            let id = message_id(&a[1]);
            tx.update_message(id, |_| Some(message(id, text(&a[2]))));
        }
        "delete" => {
            let ids: Vec<_> = list(a)[1..].iter().map(message_id).collect();
            tx.delete_messages(&ids, |_| {});
        }
        "failed-list" => reads.push(id_fields(&tx.tables().history.failed.first(peer(&a[1])))),
        "outbox" => reads.push(id_fields(&tx.unsent_and_failed_messages())),
        "pending-set" => {
            tx.set_pending_action(message_id(&a[2]), kind(&a[1]), a[3].as_str().map(|_| payload(&a[3])));
        }
        "pending-get" => {
            let action = tx.tables().history.pending_actions.action(message_id(&a[2]), kind(&a[1]));
            reads.push(json!(action.as_deref().map(payload_text)));
        }
        "pending-list" => reads.push(pending_fields(&tx.tables().history.pending_actions.actions(kind(&a[1])))),
        "pending-count" => {
            let key = summary_key(&list(a)[1..]);
            reads.push(json!(tx.tables().history.pending_actions.count(key)));
        }
        name => crate::unsupported(&format!("ops {name}")),
    }
}

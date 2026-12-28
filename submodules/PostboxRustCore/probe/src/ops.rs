use std::collections::BTreeMap;

use postbox_core::ids::PeerId;
use postbox_core::operation_log::{LogEntry, LogEntryUpdate, MergedIndexUpdate, MergedLogView};
use postbox_core::postbox::{Error, Transaction, ViewId};
use serde_json::{json, Value};

use crate::{int, long, text, Probe, Samples};

pub type Watches = BTreeMap<String, (ViewId, Samples)>;

fn peer(value: &Value) -> PeerId {
    PeerId::from_i64(text(value).parse().expect("peer id"))
}

fn payload(value: &Value) -> Vec<u8> {
    text(value).into()
}

fn payload_text(object: &[u8]) -> &str {
    std::str::from_utf8(object).expect("payload text")
}

fn log_fields(entry: &LogEntry) -> Value {
    let peer = entry.peer.to_i64().to_string();
    json!([peer, entry.local_index, entry.merged_index, payload_text(&entry.contents)])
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
        if text(&op[2]) != "merged" {
            crate::unsupported(&format!("ops watch {}", text(&op[2])));
        }
        let samples = Samples::default();
        let record = samples.clone();
        let filter = (!op[5].is_null()).then(|| peer(&op[5]));
        let (tag, limit) = (long(&op[4]) as u8, long(&op[6]) as usize);
        let id = self.postbox.watch(
            |tables| MergedLogView::new(&tables.operation_log, tag, filter, limit),
            move |view| record.push(view.entries().iter().map(log_fields).collect()),
        )?;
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
        name => crate::unsupported(&format!("ops {name}")),
    }
}

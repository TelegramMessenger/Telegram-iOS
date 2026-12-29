use postbox_core::entry_table::AccountStateView;
use postbox_core::ids::{MessageId, PeerId};
use postbox_core::message::{StoreMessage, StoredMessage};
use postbox_core::message_actions::MessageEvents;
use postbox_core::postbox::{Error, Transaction};
use serde_json::{json, Value};

use crate::fixtures::{text_message, title};
use crate::objects::{value, PEER, RECORD};
use crate::{hex, int, key, list, long, text, unsupported, Probe, Samples};

fn step(tx: &mut Transaction, a: &[Value], reads: &mut Vec<Value>) {
    let imports = &tx.tables().contact_imports;
    match text(&a[0]) {
        "setImport" => {
            let import = a[2].as_str().map(|_| RECORD.object(&a[2]));
            imports.set(&key(&a[1]), import.as_deref());
        }
        "import" => reads.push(json!(imports.get(&key(&a[1])).as_deref().map(value))),
        "importIds" => reads.push(imports.contacts().iter().map(|contact| hex(contact)).collect()),
        "importVersion" => reads.push(json!(imports.version())),
        "imports" => {
            let limit = long(&a[1]) as usize;
            let mut rows = Vec::new();
            imports.enumerate(|contact, import| {
                rows.push(json!([hex(contact), value(import)]));
                rows.len() < limit
            });
            reads.push(rows.into());
        }
        "clearImports" => imports.clear(),
        name => unsupported(&format!("maintenance tx {name}")),
    }
}

fn stored(row: &[Value]) -> StoreMessage {
    let id = MessageId { peer: PeerId::from_i64(long(&row[0])), namespace: 0, id: int(&row[1]) };
    text_message(id, int(&row[2]), text(&row[3]))
}

fn chat_message(id: &Value) -> MessageId {
    MessageId { peer: PeerId::from_i64(10), namespace: 0, id: int(id) }
}

impl Probe {
    fn message_actions(&mut self, peer: &Value, groups: &[Value]) -> Result<Vec<Value>, Error> {
        let peer = PeerId::from_i64(long(peer));
        let samples = Samples::default();
        let [stored_only, all] = [("store", MessageEvents::Stored), ("storeOrUpdate", MessageEvents::StoredOrUpdated)]
            .map(|(name, events)| {
                let samples = samples.clone();
                self.postbox.on_messages(peer, events, move |tx, messages| {
                    let rows = messages.iter().filter_map(StoreMessage::index).zip(messages).map(|(index, message)| {
                        json!([index.id.id, message.data.text, tx.message(index.id).map(|message| message.text)])
                    });
                    samples.push(json!([name, rows.collect::<Vec<_>>()]));
                })
            });
        let mut reads = Vec::new();
        for group in groups {
            for a in list(group).iter().map(list) {
                match text(&a[0]) {
                    "store" => {
                        let messages = list(&a[1]).iter().map(|row| stored(list(row))).collect();
                        self.postbox.transaction(|tx| tx.add_messages(messages))?;
                    }
                    "update" => {
                        let message = stored(&a[1..]);
                        let id = message.index().expect("an id").id;
                        self.postbox.transaction(|tx| tx.update_message(id, |_| Some(message)))?;
                    }
                    "unwatchStore" => self.postbox.unwatch(stored_only),
                    "unwatchUpdate" => self.postbox.unwatch(all),
                    name => unsupported(&format!("maintenance hooks {name}")),
                }
            }
            reads.push(samples.take().into());
        }
        [stored_only, all].into_iter().for_each(|id| self.postbox.unwatch(id));
        Ok(reads)
    }

    pub fn maintenance(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        match text(&op[1]) {
            "tx" => self.postbox.transaction(|tx| {
                let mut reads = Vec::new();
                op[2..].iter().for_each(|a| step(tx, list(a), &mut reads));
                reads
            }),
            "hooks" => self.message_actions(&op[2], &op[3..]),
            "message" => self.postbox.transaction(|tx| {
                let message = tx.message(chat_message(&op[2]));
                let fields = message.map(|message| (message.text, message.index.timestamp)).unzip();
                vec![json!(fields.0), json!(fields.1)]
            }),
            "messages" => self.postbox.transaction(|tx| {
                let messages = op[2..].iter().filter_map(|id| tx.message(chat_message(id)));
                let row = |message: StoredMessage| json!([message.index.id.id, message.text, message.index.timestamp]);
                vec![messages.map(row).collect()]
            }),
            name => unsupported(&format!("maintenance {name}")),
        }
    }

    pub fn account_states(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let (id, samples) =
            self.sample(AccountStateView::new, |view| json!(title(view.state().map(<[u8]>::to_vec).as_ref())))?;
        for batch in &op[2..] {
            self.postbox.transaction(|tx| {
                for name in list(batch) {
                    tx.set_account_state(PEER.object(&json!([91, name])));
                }
            })?;
        }
        self.postbox.unwatch(id);
        Ok(samples.take())
    }
}

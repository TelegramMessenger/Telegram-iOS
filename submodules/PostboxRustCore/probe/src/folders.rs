use postbox_core::additional_chats::AdditionalChatsView;
use postbox_core::chat_views::LatestChatHoleView;
use postbox_core::host::Object;
use postbox_core::ids::{MessageId, MessageIndex, PeerId};
use postbox_core::postbox::{Error, Transaction};
use serde_json::{json, Value};

use crate::fixtures::{object, value};
use crate::unread::flag;
use crate::{int, list, text, unsupported, Probe};

fn item(value: &Value) -> Object {
    object(&json!({"peer": value[0], "includesEmpty": flag(&value[1])}))
}

fn items(items: &[Object]) -> Value {
    let row = |item: &Object| {
        let item = value(item);
        json!([item["peer"], item["includesEmpty"]])
    };
    items.iter().map(row).collect()
}

fn step(tx: &mut Transaction, a: &Value, reads: &mut Vec<Value>) {
    let hole = |value: &Value| MessageIndex {
        id: MessageId { peer: PeerId::from_i64(7), namespace: 0, id: int(value) },
        timestamp: int(value),
    };
    match text(&a[0]) {
        "hole" => tx.add_chat_list_hole(int(&a[1]), hole(&a[2])),
        "move" => tx.replace_chat_list_hole(int(&a[1]), hole(&a[2]), a[3].as_i64().map(|_| hole(&a[3]))),
        "holes" => {
            let holes = tx.tables().chat_list.holes(int(&a[1]));
            reads.push(holes.iter().map(|hole| hole.timestamp).collect());
        }
        "replace" => tx.replace_additional_chats(list(&a[1]).iter().map(item).collect()),
        "items" => reads.push(items(&tx.tables().additional_chats.all())),
        name => unsupported(&format!("folders {name}")),
    }
}

impl Probe {
    fn watch_folder(&mut self, op: &[Value]) -> Result<(), Error> {
        let (mode, group, samples) = (text(&op[2]), int(&op[3]), self.folders.samples.clone());
        let postbox = &mut self.postbox;
        self.folders.id = Some(match mode {
            "holes" => postbox.watch(
                |tables| LatestChatHoleView::new(tables, group),
                move |view| samples.push(json!(view.hole().map(|hole| hole.timestamp))),
            )?,
            "items" => postbox.watch(
                |tables| AdditionalChatsView::new(&tables.additional_chats),
                move |view| samples.push(items(view.items())),
            )?,
            name => unsupported(&format!("folder watch {name}")),
        });
        Ok(())
    }

    pub fn folders(&mut self, op: &[Value]) -> Result<Vec<Value>, Error> {
        let action = text(&op[1]);
        if action == "tx" {
            return self.postbox.transaction(|tx| {
                let mut reads = Vec::new();
                op[2..].iter().for_each(|a| step(tx, a, &mut reads));
                reads
            });
        }
        if matches!(action, "watch" | "stop") {
            if let Some(id) = self.folders.id.take() {
                self.postbox.unwatch(id);
            }
        }
        if action == "watch" {
            self.folders.samples.take();
            self.watch_folder(op)?;
        }
        Ok(self.folders.samples.take())
    }
}
